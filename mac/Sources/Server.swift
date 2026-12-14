import Foundation
import Network

/// Local HTTP + Server-Sent Events server on 127.0.0.1:4777.
/// Same protocol as the old Node server: Claude Code hooks POST /hook,
/// the browser extension POSTs /browser, the room page listens on /events.
final class Server {
    static let port: UInt16 = 4777

    private let queue = DispatchQueue(label: "agentroom.server")
    private var listener: NWListener?
    private var streams: [ObjectIdentifier: NWConnection] = [:]
    private var lastBySession: [String: [String: Any]] = [:]
    private var seenHook: Double = 0
    private var seenBrowser: Double = 0
    private var pingTimer: DispatchSourceTimer?
    private let page: Data

    /// Supplies desktop-app status for /status. Must be thread-safe.
    var appStatus: () -> [String: Any] = { [:] }
    /// Called on the main queue whenever the set of sessions changes.
    var onChange: (([[String: Any]]) -> Void)?
    private(set) var isListening = false

    init(page: Data) { self.page = page }

    // MARK: - Lifecycle

    func start() {
        queue.async { self.listen() }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 15, repeating: 15)
        t.setEventHandler { [weak self] in self?.writeAll(Data(": ping\n\n".utf8)) }
        t.resume()
        pingTimer = t
    }

    private func listen() {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Server.port)!)
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    self.isListening = true
                    Log.write("Listening on http://127.0.0.1:\(Server.port)")
                case .failed(let err):
                    self.isListening = false
                    Log.write("Server failed (\(err)). Retrying in 5 seconds.")
                    l.cancel()
                    self.queue.asyncAfter(deadline: .now() + 5) { self.listen() }
                default: break
                }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            Log.write("Could not start server: \(error). Retrying in 5 seconds.")
            queue.asyncAfter(deadline: .now() + 5) { self.listen() }
        }
    }

    // MARK: - Events

    /// Thread-safe entry point for events from the desktop app watcher.
    func publish(_ ev: [String: Any]) { queue.async { self.broadcast(ev) } }

    private func broadcast(_ ev: [String: Any]) {
        guard let sid = ev["sid"] as? String, let kind = ev["kind"] as? String else { return }
        if kind == "end" {
            lastBySession[sid] = nil
        } else if kind == "presence", var prev = lastBySession[sid] {
            prev["ts"] = ev["ts"]; lastBySession[sid] = prev
        } else {
            lastBySession[sid] = ev
        }
        if let json = Server.json(ev) {
            var d = Data("data: ".utf8); d.append(json); d.append(Data("\n\n".utf8))
            writeAll(d)
        }
        if kind != "presence" {
            Log.write("\(ev["source"] ?? "") \(kind) \(ev["tool"] ?? "") \(ev["detail"] ?? "")")
        }
        let snapshot = Array(lastBySession.values)
        DispatchQueue.main.async { self.onChange?(snapshot) }
    }

    private func writeAll(_ d: Data) {
        for (id, c) in streams {
            c.send(content: d, completion: .contentProcessed { [weak self] err in
                if err != nil { self?.queue.async { self?.drop(id) } }
            })
        }
    }

    private func drop(_ id: ObjectIdentifier) {
        if let c = streams.removeValue(forKey: id) { c.cancel() }
    }

    // MARK: - HTTP

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self = self else { return }
            var b = buffer
            if let data = data { b.append(data) }
            if err != nil { c.cancel(); return }
            guard let sep = b.range(of: Data("\r\n\r\n".utf8)) else {
                if done || b.count > 1_000_000 { c.cancel() } else { self.read(c, b) }
                return
            }
            let head = String(decoding: b.subdata(in: 0..<sep.lowerBound), as: UTF8.self)
            let lines = head.components(separatedBy: "\r\n")
            let first = lines[0].split(separator: " ")
            guard first.count >= 2 else { c.cancel(); return }
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let i = line.firstIndex(of: ":") else { continue }
                headers[line[..<i].lowercased()] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
            let length = min(Int(headers["content-length"] ?? "0") ?? 0, 2_000_000)
            let bodyStart = sep.upperBound
            if b.count - bodyStart < length {
                if done { c.cancel() } else { self.read(c, b) }
                return
            }
            let body = b.subdata(in: bodyStart..<(bodyStart + length))
            let path = String(first[1].split(separator: "?").first ?? "")
            self.route(c, method: String(first[0]), path: path, headers: headers, body: body)
        }
    }

    private func route(_ c: NWConnection, method: String, path: String, headers: [String: String], body: Data) {
        switch (method, path) {
        case ("GET", "/"), ("GET", "/index.html"):
            respond(c, "200 OK", "text/html; charset=utf-8", page)
        case ("GET", "/events"):
            openStream(c)
        case ("POST", "/hook"), ("POST", "/browser"):
            // Requiring JSON stops web pages from posting fake events: browsers must send a
            // CORS preflight first for that content type, and this server never approves one.
            guard (headers["content-type"] ?? "").contains("application/json") else {
                respond(c, "415 Unsupported Media Type", nil, Data()); return
            }
            if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                let ev = path == "/hook" ? Normalize.claudeCode(obj) : Normalize.browser(obj)
                if let ev = ev {
                    let now = Date().timeIntervalSince1970 * 1000
                    if path == "/hook" { seenHook = now } else { seenBrowser = now }
                    if ev["kind"] as? String != "hello" { broadcast(ev) }
                }
            }
            respond(c, "204 No Content", nil, Data())
        case ("GET", "/status"):
            let apps = appStatus()
            let s: [String: Any] = ["ok": true, "now": Date().timeIntervalSince1970 * 1000,
                                    "lastHook": seenHook, "lastBrowser": seenBrowser, "apps": apps]
            respond(c, "200 OK", "application/json", Server.json(s) ?? Data())
        case ("GET", "/health"):
            respond(c, "200 OK", "text/plain", Data("ok".utf8))
        default:
            respond(c, "404 Not Found", nil, Data())
        }
    }

    private func respond(_ c: NWConnection, _ status: String, _ type: String?, _ body: Data) {
        var h = "HTTP/1.1 \(status)\r\nConnection: close\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\n"
        if let type = type { h += "Content-Type: \(type)\r\n" }
        h += "\r\n"
        var d = Data(h.utf8); d.append(body)
        c.send(content: d, completion: .contentProcessed { _ in c.cancel() })
    }

    private func openStream(_ c: NWConnection) {
        let cutoff = Date().timeIntervalSince1970 * 1000 - 2 * 3600 * 1000
        lastBySession = lastBySession.filter { (($0.value["ts"] as? Double) ?? 0) >= cutoff }
        var d = Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: keep-alive\r\n\r\nevent: snapshot\ndata: ".utf8)
        d.append(Server.json(Array(lastBySession.values)) ?? Data("[]".utf8))
        d.append(Data("\n\n".utf8))
        let id = ObjectIdentifier(c)
        streams[id] = c
        c.send(content: d, completion: .contentProcessed { _ in })
        watchClose(c, id)
    }

    /// Keeps a read pending so we notice when the page goes away.
    private func watchClose(_ c: NWConnection, _ id: ObjectIdentifier) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, done, err in
            guard let self = self else { return }
            if done || err != nil { self.drop(id) } else { self.watchClose(c, id) }
        }
    }

    static func json(_ obj: Any) -> Data? {
        guard JSONSerialization.isValidJSONObject(obj) else { return nil }
        return try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes])
    }
}

/// Turns raw inputs into the room's small event format, keeping only what the room needs.
enum Normalize {
    static let kinds: [String: String] = [
        "SessionStart": "start", "UserPromptSubmit": "prompt", "PreToolUse": "tool", "PostToolUse": "toolDone",
        "Notification": "notify", "Stop": "stop", "SubagentStop": "subStop", "SessionEnd": "end", "PreCompact": "compact",
    ]

    static func now() -> Double { Date().timeIntervalSince1970 * 1000 }
    static func clip(_ s: String, _ n: Int) -> String { String(s.prefix(n)) }
    static func base(_ p: String) -> String { p.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "" }

    static func claudeCode(_ p: [String: Any]) -> [String: Any]? {
        guard let name = p["hook_event_name"] as? String, let kind = kinds[name],
              let session = p["session_id"] as? String, !session.isEmpty else { return nil }
        if kind == "notify", let msg = p["message"] as? String,
           msg.range(of: "waiting for your input", options: .caseInsensitive) != nil { return nil }
        var ev: [String: Any] = ["sid": "cc-" + clip(session, 64), "source": "claude-code",
                                 "project": clip(base(p["cwd"] as? String ?? ""), 30), "kind": kind, "ts": now()]
        if let tool = p["tool_name"] as? String {
            ev["tool"] = clip(tool, 60)
            if kind == "tool" { ev["detail"] = detail(tool, p["tool_input"] as? [String: Any]) }
        }
        return ev
    }

    /// File name only, or the first word of a shell command, or a host name.
    static func detail(_ tool: String, _ input: [String: Any]?) -> String {
        guard let input = input else { return "" }
        for key in ["file_path", "notebook_path", "path"] {
            if let f = input[key] as? String, !f.isEmpty { return clip(base(f), 40) }
        }
        if tool == "Bash", let cmd = input["command"] as? String {
            let words = cmd.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                .map(String.init)
                .filter { $0.range(of: "^\\w+=", options: .regularExpression) == nil }
            return clip(base(words.first ?? ""), 20)
        }
        if tool == "WebFetch", let u = input["url"] as? String { return URL(string: u)?.host ?? "" }
        return ""
    }

    static func browser(_ p: [String: Any]) -> [String: Any]? {
        guard let source = p["source"] as? String, ["chatgpt", "claude-web"].contains(source),
              let kind = p["kind"] as? String, ["prompt", "stop", "presence", "end", "hello"].contains(kind),
              let sid = p["sid"] as? String, !sid.isEmpty else { return nil }
        return ["sid": source + "-" + clip(sid, 40), "source": source, "kind": kind, "ts": now()]
    }
}

enum Log {
    static let url: URL = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("Agent Room.log")
    }()
    private static let q = DispatchQueue(label: "agentroom.log")
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()

    static func write(_ s: String) {
        q.async {
            let line = "\(fmt.string(from: Date())) \(s)\n"
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int, size > 2_000_000 {
                try? FileManager.default.removeItem(at: url)
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}

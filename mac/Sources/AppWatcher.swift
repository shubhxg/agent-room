import Foundation

/// Watches the Claude and ChatGPT desktop apps through their processes.
/// - app open / closed        -> character walks in / leaves
/// - CPU clearly above rest   -> character is busy writing a reply
/// Only process CPU time is read; nothing inside the apps is touched.
final class AppWatcher {
    struct App { let key: String; let sid: String; let source: String; let marker: String }
    static let apps = [
        App(key: "claude", sid: "claude-desktop-app", source: "claude-desktop", marker: "/Claude.app/Contents/"),
        App(key: "chatgpt", sid: "chatgpt-desktop-app", source: "chatgpt-desktop", marker: "/ChatGPT.app/Contents/"),
    ]

    private struct State {
        var running = false, busy = false
        var cpu = 0.0, base: Double? = nil
        var hiSince = 0.0, loSince = 0.0
        var prevPids: [String: Double]? = nil
        var prevAt = 0.0, lastPresence = 0.0
    }

    let interval = 1.5
    let busyOver = 10.0    // CPU points above the app's resting level
    let busyMin = 8.0      // and at least this much CPU in total
    let enterMs = 2000.0   // sustained work before typing starts
    let exitMs = 5000.0    // sustained calm before it counts as finished
    let presenceMs = 30000.0

    private let queue = DispatchQueue(label: "agentroom.apps")
    private var states: [String: State] = [:]
    private var timer: DispatchSourceTimer?
    private let emit: ([String: Any]) -> Void

    init(emit: @escaping ([String: Any]) -> Void) {
        self.emit = emit
        for a in AppWatcher.apps { states[a.key] = State() }
    }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: interval)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    /// Thread-safe snapshot for the Connections panel.
    func status() -> [String: Any] {
        queue.sync {
            var o: [String: Any] = [:]
            for a in AppWatcher.apps {
                let s = states[a.key]!
                o[a.key] = ["running": s.running, "busy": s.busy, "cpu": Int(s.cpu.rounded()),
                            "rest": s.base.map { Int($0.rounded()) as Any } ?? NSNull()]
            }
            return o
        }
    }

    private func tick() {
        guard let out = AppWatcher.ps() else { return } // keep last state if ps fails
        sample(out, now: Date().timeIntervalSince1970 * 1000)
    }

    static func ps() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axww", "-o", "pid=,time=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// "0:01.23", "12:34.56", "1:02:03.45", "1-02:03:04" -> seconds
    static func cpuSeconds(_ t: String) -> Double? {
        var days = 0.0, rest = Substring(t)
        if let dash = t.firstIndex(of: "-") { days = Double(t[..<dash]) ?? 0; rest = t[t.index(after: dash)...] }
        var total = 0.0
        for part in rest.split(separator: ":") {
            guard let v = Double(part) else { return nil }
            total = total * 60 + v
        }
        return total + days * 86400
    }

    /// pid -> cumulative CPU seconds for each watched app.
    static func parse(_ out: String) -> [String: [String: Double]] {
        var totals: [String: [String: Double]] = [:]
        for line in out.split(separator: "\n") {
            let cols = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard cols.count == 3, Int(cols[0]) != nil else { continue }
            let path = String(cols[2])
            guard let app = apps.first(where: { path.contains($0.marker) }),
                  let secs = cpuSeconds(String(cols[1])) else { continue }
            totals[app.key, default: [:]][String(cols[0])] = secs
        }
        return totals
    }

    private func send(_ app: App, _ kind: String) {
        emit(["sid": app.sid, "source": app.source, "kind": kind, "ts": Date().timeIntervalSince1970 * 1000])
    }

    func sample(_ out: String, now: Double) {
        let totals = AppWatcher.parse(out)
        for app in AppWatcher.apps {
            var s = states[app.key]!
            defer { states[app.key] = s }
            guard let pids = totals[app.key] else {
                if s.running { if s.busy { send(app, "stop") }; send(app, "end") }
                s = State()
                continue
            }
            if !s.running { s.running = true; s.lastPresence = now; send(app, "start") }
            if let prev = s.prevPids {
                // Only count processes seen in both samples, so helpers starting or quitting never look like spikes.
                var used = 0.0
                for (pid, secs) in pids { if let p = prev[pid] { used += max(0, secs - p) } }
                let dt = (now - s.prevAt) / 1000
                s.cpu = dt > 0 ? used / dt * 100 : 0
                if s.base == nil { s.base = s.cpu }
                let base = s.base!
                let busyNow = s.cpu >= max(busyMin, base + busyOver)
                let calmNow = s.cpu < max(busyMin * 0.6, base + busyOver / 2)
                if !s.busy {
                    if !busyNow {
                        s.hiSince = 0
                        s.base = base * 0.9 + s.cpu * 0.1 // learn the resting level only while calm
                    } else {
                        if s.hiSince == 0 { s.hiSince = s.prevAt }
                        if now - s.hiSince >= enterMs { s.busy = true; s.loSince = 0; send(app, "busy") }
                    }
                } else if !calmNow {
                    s.loSince = 0
                } else {
                    if s.loSince == 0 { s.loSince = s.prevAt }
                    if now - s.loSince >= exitMs { s.busy = false; s.hiSince = 0; send(app, "stop") }
                }
            }
            s.prevPids = pids
            s.prevAt = now
            if now - s.lastPresence >= presenceMs { s.lastPresence = now; send(app, "presence") }
        }
    }
}

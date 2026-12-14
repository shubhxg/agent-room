import Foundation

/// Adds or removes the Agent Room hooks in ~/.claude/settings.json.
/// Same entries as the old install-hooks.js, so existing installs keep working.
enum Hooks {
    static let tag = "# agent-room"
    static let command = "curl -s -m 1 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:\(Server.port)/hook >/dev/null 2>&1 || true \(tag)"
    static let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification",
                         "Stop", "SubagentStop", "PreCompact", "SessionEnd"]
    static let toolEvents: Set<String> = ["PreToolUse", "PostToolUse"]

    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }

    enum HookError: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self { case .unreadable(let why): return "Your Claude Code settings file couldn't be read (\(why)), so it was left unchanged." }
        }
    }

    static func isInstalled() -> Bool {
        guard let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else { return false }
        return text.contains(tag)
    }

    static func install() throws { try update(add: true) }
    static func uninstall() throws { try update(add: false) }

    private static func update(add: Bool) throws {
        let fm = FileManager.default
        var settings: [String: Any] = [:]
        if let data = try? Data(contentsOf: file) {
            let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw HookError.unreadable("it isn't valid JSON")
                }
                settings = obj
            }
            try data.write(to: file.appendingPathExtension("agent-room-backup"))
        } else if !add {
            return
        } else {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        // Drop earlier Agent Room entries first, so running this twice is safe; other hooks are kept.
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            let cleaned: [[String: Any]] = groups.compactMap { g in
                var g = g
                let list = (g["hooks"] as? [[String: Any]] ?? []).filter { !(($0["command"] as? String) ?? "").contains(tag) }
                if list.isEmpty { return nil }
                g["hooks"] = list
                return g
            }
            hooks[event] = cleaned.isEmpty ? nil : cleaned
        }
        if add {
            for event in events {
                var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": 5]]]
                if toolEvents.contains(event) { group["matcher"] = "*" }
                var list = hooks[event] as? [[String: Any]] ?? []
                list.append(group)
                hooks[event] = list
            }
        }
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        let out = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
        try out.write(to: file) // not atomic, so a symlinked settings file stays a symlink
    }
}

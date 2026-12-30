import Foundation
import SQLite3

/// Codex CLI in a tab. Its terminal UI tells the terminal what it is doing (OSC 7501, see `TerminalView.program`), but runs the work
/// in a background server it shares with every other Codex. So no process or file of Codex belongs to one tab: the conversation of a tab
/// is looked up in Codex's state database by the tab's folder, the name Codex puts in the title and when the conversation last changed.
enum Codex {
    struct Thread: Equatable {
        var id: String
        var name: String
        var updated: Double
        var rollout: String
    }

    /// Where Codex keeps its files unless told otherwise.
    static var defaultHome: String { Files.home + "/.codex" }

    /// Whether a folder is `defaultHome`, also when reached another way (/tmp is /private/tmp).
    static func isDefault(_ home: String) -> Bool {
        func real(_ p: String) -> String { URL(fileURLWithPath: p).resolvingSymlinksInPath().standardizedFileURL.path }
        return home == defaultHome || real(home) == real(defaultHome)
    }

    /// CODEX_HOME of a process, or .codex in its home folder.
    static func home(_ environment: [String]) -> String {
        if let v = environment.first(where: { $0.hasPrefix("CODEX_HOME=/") }) { return String(v.dropFirst(11)) }
        return (environment.first { $0.hasPrefix("HOME=/") }.map { String($0.dropFirst(5)) } ?? Files.home) + "/.codex"
    }

    /// The program that sends a terminal Codex's reports: the Codex terminal UI on it, or else the program in front (`front`), as when
    /// Codex was installed with npm and runs under node. Codex's servers and `codex exec` say nothing to the terminal, so they do not count.
    static func pid(on tty: UInt32, front: pid_t?) -> Int32? {
        let servers: Set = ["app-server", "exec", "e", "exec-server", "mcp", "mcp-server", "remote-control"]
        let named = Processes.list(UInt32(PROC_TTY_ONLY), tty).first { pid in
            ClaudeWatch.processName(pid)?.hasPrefix("codex") == true && !ClaudeWatch.launch(of: pid).arguments.dropFirst().contains(where: servers.contains)
        }
        if let named { return named }
        guard let front, !Processes.atPrompt(front) else { return nil }
        return front
    }

    /// The name of the conversation in a title Codex set: "⠋ [ ! ] Action Required | name | folder". Empty before it has one.
    static func name(inTitle title: String, cwd: String) -> String {
        var s = Substring(title).drop { $0 == " " || ("\u{2800}"..."\u{28FF}").contains($0) }
        if let r = s.range(of: "^\\[ . \\] Action Required \\| ", options: .regularExpression) { s = s[r.upperBound...] }
        let folder = (cwd as NSString).lastPathComponent
        if s.hasSuffix(" | " + folder) { s = s.dropLast(folder.count + 3) }
        return s == folder ? "" : String(s)
    }

    /// The newest state database: state_5.sqlite, and a later version may add state_6.sqlite.
    private static func database(_ home: String) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []
        let versions = names.compactMap { n -> (Int, String)? in
            guard n.hasPrefix("state_"), n.hasSuffix(".sqlite"), let v = Int(n.dropFirst(6).dropLast(7)) else { return nil }
            return (v, home + "/" + n)
        }
        return versions.max { $0.0 < $1.0 }?.1
    }

    /// Runs a query that reads threads (id, name, updated_at_ms, rollout_path) with one text parameter.
    private static func query(_ home: String, _ sql: String, _ value: String) -> [Thread] {
        guard let path = database(home) else { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 200)
        var st: OpaquePointer?
        defer { sqlite3_finalize(st) }
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_text(st, 1, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        var out: [Thread] = []
        while sqlite3_step(st) == SQLITE_ROW {
            func text(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
            out.append(Thread(id: text(0), name: text(1), updated: Double(sqlite3_column_int64(st, 2)) / 1000, rollout: text(3)))
        }
        return out
    }

    /// The conversations of a folder, newest first. A subagent's (its source is JSON) and archived ones are left out.
    /// A conversation without a name shows its first message in the title, so that stands in for the name.
    static func threads(cwd: String, home: String) -> [Thread] {
        query(home, "SELECT id, COALESCE(NULLIF(name, ''), title), updated_at_ms, rollout_path FROM threads WHERE cwd = ?1 AND archived = 0 AND source NOT LIKE '{%' ORDER BY updated_at_ms DESC LIMIT 40", cwd)
    }

    static func thread(id: String, home: String) -> Thread? {
        query(home, "SELECT id, COALESCE(NULLIF(name, ''), title), updated_at_ms, rollout_path FROM threads WHERE id = ?1", id).first
    }

    /// The conversation a tab shows. The surest sign is the last message sent in it, which is on the tab's screen (`screen`): two Codex tabs
    /// in one folder that are given work at the same moment often get the same name. Without it: the conversation with the name in the
    /// title (cut with "..." when long) that changed when the tab's state last did (`at`). `taken`: conversations other tabs show.
    static func thread(cwd: String, name: String, at: Date, home: String, taken: Set<String>, screen: () -> String) -> Thread? {
        let all = threads(cwd: cwd, home: home).filter { !taken.contains($0.id) }
        func named(_ t: Thread) -> Bool {
            guard !name.isEmpty else { return false }
            return t.name == name || name.hasSuffix("...") && t.name.hasPrefix(name.dropLast(3))
        }
        let near = all.filter { abs($0.updated - at.timeIntervalSince1970) < 20 }
        // Lines wrap at the terminal's width, so compare without spaces. Older conversations can have the same message, so the ones
        // that just changed come first.
        var shown: String?
        func onScreen(_ list: [Thread]) -> Thread? {
            guard list.count > 1 else { return nil }
            let list = list.sorted { $0.updated > $1.updated }
            shown = shown ?? screen().filter { !$0.isWhitespace }
            let seen = list.prefix(8).filter { t in
                lastPrompt(t.rollout).map { String($0.filter { !$0.isWhitespace }.prefix(80)) }.map { $0.count >= 4 && shown!.contains($0) } ?? false
            }
            return seen.first   // the newest: `threads` lists the latest change first
        }
        return onScreen(near) ?? near.first(where: named) ?? (near.count == 1 ? near[0] : nil)
            ?? (name.isEmpty ? nil : onScreen(all.filter(named)) ?? all.first(where: named))
    }

    /// Codex's limits as it last saw them: each turn writes them into its conversation's record (`rate_limits` of a `token_count` event).
    /// The newest record of the last week across `homes` has the latest. nil when there is none.
    nonisolated static func readUsage(homes: [String]) -> Usage? {
        let fm = FileManager.default, day = DateFormatter()
        day.dateFormat = "yyyy/MM/dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        var newest: (path: String, at: Date)?
        for home in Set(homes) {
            for back in 0..<8 {
                let dir = home + "/sessions/" + day.string(from: Date().addingTimeInterval(Double(-back) * 86400))
                for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasPrefix("rollout-") && name.hasSuffix(".jsonl") {
                    let path = dir + "/" + name
                    guard let at = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date, at > newest?.at ?? .distantPast else { continue }
                    newest = (path, at)
                }
            }
        }
        guard let path = newest?.path, let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > (1 << 20) ? end - (1 << 20) : 0)
        guard let data = try? h.readToEnd() else { return nil }
        let mark = Data("\"rate_limits\"".utf8)
        for line in data.split(separator: 10).reversed() where line.range(of: mark) != nil {
            guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let limits = (d["payload"] as? [String: Any])?["rate_limits"] as? [String: Any] else { continue }
            let windows = ["primary", "secondary"].compactMap { key -> Usage.Window? in
                guard let w = limits[key] as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
                let minutes = (w["window_minutes"] as? NSNumber)?.intValue ?? 0
                let label = minutes > 0 && minutes % 1440 == 0 ? "\(minutes / 1440)d" : "\(max(1, minutes / 60))h"
                return Usage.Window(label: label, percent: Int(used.rounded()), reset: (w["resets_at"] as? NSNumber)?.doubleValue ?? 0)
            }
            guard !windows.isEmpty else { continue }
            return Usage(name: "codex", plan: limits["plan_type"] as? String, windows: windows)
        }
        return nil
    }

    /// The last message the person sent in a conversation, from its record. Codex adds its own context as user messages in tags (<environment_context>).
    static func lastPrompt(_ rollout: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: rollout) else { return nil }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > (1 << 19) ? end - (1 << 19) : 0)
        guard let data = try? h.readToEnd() else { return nil }
        for line in data.split(separator: 10).reversed() {
            guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], d["type"] as? String == "response_item",
                  let p = d["payload"] as? [String: Any], p["type"] as? String == "message", p["role"] as? String == "user",
                  let text = (p["content"] as? [[String: Any]])?.compactMap({ $0["text"] as? String }).joined(separator: "\n"),
                  !text.hasPrefix("<") else { continue }
            return text
        }
        return nil
    }

    /// Command that resumes the conversation. nil if it is not saved (nothing was ever said) or it is open in another tab.
    @MainActor static func command(_ s: SavedSession) -> String? {
        guard s.id.range(of: "^[0-9a-fA-F-]{36}$", options: .regularExpression) != nil, !live().contains(s.id),
              thread(id: s.id, home: s.configDir ?? Files.home + "/.codex") != nil else { return nil }
        // This is typed into a shell, where a control character acts as a key (⌃C, Enter) even inside quotes.
        guard !([s.cwd, s.configDir ?? ""] + s.flags).contains(where: { $0.unicodeScalars.contains { $0.properties.generalCategory == .control } }) else { return nil }
        return line(s)
    }

    static func line(_ s: SavedSession) -> String {
        let home = s.configDir.map { "CODEX_HOME=\(ClaudeResume.quote($0)) " } ?? ""
        return "cd \(ClaudeResume.quote(s.cwd)) && \(home)codex resume \(s.id)" + s.flags.map { " " + ClaudeResume.quote($0) }.joined()
    }

    /// Conversations open in a tab now. Set by `Windows`, which knows the tabs.
    @MainActor static var live: () -> Set<String> = { [] }

    /// The options of a running Codex that `codex resume` takes too.
    static func keptFlags(_ argv: [String]) -> [String] {
        let withValue: Set = ["-m", "--model", "-s", "--sandbox", "-a", "--ask-for-approval", "-p", "--profile", "--add-dir", "-c", "--config",
                              "--enable", "--disable", "--local-provider", "--remote", "--remote-auth-token-env"]
        let alone: Set = ["--dangerously-bypass-approvals-and-sandbox", "--dangerously-bypass-hook-trust", "--approve-for-me", "--search", "--oss",
                          "--no-alt-screen", "--no-daemon", "--strict-config"]
        var out: [String] = [], i = 1
        while i < argv.count {
            let a = argv[i]
            if alone.contains(a) {
                out.append(a)
            } else if withValue.contains(a), i + 1 < argv.count {
                out += [a, argv[i + 1]]
                i += 1
            } else if let eq = a.firstIndex(of: "="), withValue.contains(String(a[..<eq])) {
                out.append(a)
            }
            i += 1
        }
        return out
    }

    /// The beginning of the last reply, for the notification body.
    static func lastReply(_ id: String, home: String) -> String? {
        guard let path = thread(id: id, home: home)?.rollout, let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > (1 << 20) ? end - (1 << 20) : 0)
        guard let data = try? h.readToEnd() else { return nil }
        for line in data.split(separator: 10).reversed() {
            guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let p = d["payload"] as? [String: Any] else { continue }
            var text: String?
            if d["type"] as? String == "event_msg", p["type"] as? String == "task_complete" {
                text = p["last_agent_message"] as? String
            } else if d["type"] as? String == "response_item", p["type"] as? String == "message", p["role"] as? String == "assistant" {
                text = (p["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: " ")
            }
            let flat = text?.replacingOccurrences(of: "[*`#]+", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            if let t = flat.trimmedOrNil { return String(t.prefix(140)) }
        }
        return nil
    }
}

import Foundation

enum ClaudeResume {
    /// Command that resumes the session. nil if there is no transcript (nothing was ever said) or it is already running elsewhere.
    @MainActor static func command(_ s: SavedSession) -> String? {
        if s.agent == .codex { return Codex.command(s) }
        guard s.id.range(of: "^[0-9a-fA-F-]{36}$", options: .regularExpression) != nil, hasTranscript(s), !isLive(s.id) else { return nil }
        // This is typed into a shell, where a control character acts as a key (⌃C, Enter) even inside quotes.
        guard !([s.cwd, s.configDir ?? ""] + s.flags).contains(where: { $0.unicodeScalars.contains { $0.properties.generalCategory == .control } }) else { return nil }
        let flags = s.flags.map(quote).joined(separator: " ")
        // A session resumes only from the folder it started in, and a Code Mode session only with its variable. States saved before we recorded it (nil) may hold either kind.
        let dir = s.configDir.map { "CLAUDE_CONFIG_DIR=\(quote($0)) " } ?? ""
        return "cd \(quote(s.cwd)) && \(dir)\(s.codeMode == false ? "" : "CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1 ")claude --resume \(s.id)" + (flags.isEmpty ? "" : " " + flags)
    }

    static func quote(_ s: String) -> String {
        if !s.isEmpty, s.range(of: "[^A-Za-z0-9_./:=@%+-]", options: .regularExpression) == nil { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func transcript(_ id: String, cwd: String) -> String? {
        let fm = FileManager.default
        let slug = cwd.replacingOccurrences(of: "[^A-Za-z0-9]", with: "-", options: .regularExpression)
        let roots = Files.claudeDirs.map { $0 + "/projects" }
        let direct = roots.map { "\($0)/\(slug)/\(id).jsonl" }
        if let p = direct.first(where: fm.fileExists) { return p }
        let all = roots.lazy.flatMap { r in ((try? fm.contentsOfDirectory(atPath: r)) ?? []).map { "\(r)/\($0)/\(id).jsonl" } }
        return all.first(where: fm.fileExists)
    }

    private static func hasTranscript(_ s: SavedSession) -> Bool { transcript(s.id, cwd: s.cwd) != nil }
    /// Claudes going down because their tab was just closed. Reopening right away must not treat them as "already running".
    @MainActor static var closing: Set<Int32> = []
    @MainActor private static func isLive(_ id: String) -> Bool { ClaudeWatch.readSessions().contains { $0.id == id && !closing.contains($0.pid) } }

    /// Relaunching right after a crash, the previous Claudes may still be going down. Wait a little, or they look "running elsewhere" and are not resumed.
    static func waitForDying(_ ids: Set<String>) {
        let until = Date().addingTimeInterval(5)
        while Date() < until, ClaudeWatch.readSessions().contains(where: { ids.contains($0.id) }) { usleep(100_000) }
    }

    /// The arguments of a running Claude that are also needed when resuming.
    static func keptFlags(_ argv: [String]) -> [String] {
        let withValue: Set = ["--permission-mode", "--model", "--effort", "--add-dir", "--agent"]
        let alone: Set = ["--dangerously-skip-permissions", "--allow-dangerously-skip-permissions"]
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
    static func lastReply(_ id: String, cwd: String) -> String? {
        guard let path = transcript(id, cwd: cwd), let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > (1 << 20) ? end - (1 << 20) : 0)
        guard let data = try? h.readToEnd() else { return nil }
        for line in data.split(separator: 10).reversed() {
            guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], d["type"] as? String == "assistant",
                  let content = (d["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            let text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: " ")
            let flat = text.replacingOccurrences(of: "[*`#]+", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            if let t = Optional(flat).trimmedOrNil { return String(t.prefix(140)) }
        }
        return nil
    }
}

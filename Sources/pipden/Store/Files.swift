import Foundation

/// Where this app keeps its files. Under PIPDEN_HOME if set, so a test run does not touch the real state.
enum Files {
    static let dir: URL = {
        let env = Env.test("PIPDEN_HOME")
        let base = env.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("pipden")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return base
    }()
    static let state = dir.appendingPathComponent("state.json")
    static let alive = dir.appendingPathComponent("alive")
    static let history = dir.appendingPathComponent("history")
    static let socket = dir.appendingPathComponent("control.sock")

    /// What each Claude's status line script writes for us (`StatusLine`).
    static let status = dir.appendingPathComponent("status")

    static let home = NSHomeDirectory()
    /// Claude Code's folders: the usual one, then any CLAUDE_CONFIG_DIR seen in a tab (`ClaudeWatch.learn`). Changed only on the main thread.
    nonisolated(unsafe) static var claudeDirs = [home + "/.claude"]
    /// Where Claude hooks write usage, subagents and background shells (docs/integrations.md).
    static let usageDir = home + "/.local/state/pipden-usage"

    /// Files other programs write for us. A pipe would block the app and a huge file would fill its memory, so neither is read.
    static func small(_ path: String) -> Data? {
        var st = stat()
        guard stat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= 1 << 20 else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    static func loadState() -> SavedState? {
        guard let data = try? Data(contentsOf: state) else { return lastGood() }
        do {
            return try decoder.decode(SavedState.self, from: data)
        } catch {
            // Overwriting an unreadable state file would leave no way to recover. Move it aside.
            let bad = dir.appendingPathComponent("state-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: state, to: bad)
            NSLog("pipden: unreadable state file moved to %@: %@", bad.lastPathComponent, "\(error)")
            return lastGood()
        }
    }

    /// When the state file is missing or broken: the newest readable copy we kept.
    private static func lastGood() -> SavedState? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: history.path)) ?? []).sorted().reversed()
        for name in names {
            guard let data = try? Data(contentsOf: history.appendingPathComponent(name)), let s = try? decoder.decode(SavedState.self, from: data) else { continue }
            NSLog("pipden: restored from %@", name)
            return s
        }
        return nil
    }

    nonisolated(unsafe) private static var lastSaved: Data?
    static func save(_ s: SavedState) {
        do {
            let data = try encoder.encode(s)
            guard data != lastSaved else { return }
            try data.write(to: state, options: .atomic)
            lastSaved = data
        } catch {
            NSLog("pipden: save failed %@", "\(error)")
        }
    }

    /// Keeps one copy of the state at launch and every hour (the last 48).
    static func keepHistory() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: state.path) else { return }
        try? fm.createDirectory(at: history, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        try? fm.copyItem(at: state, to: history.appendingPathComponent("state-\(f.string(from: Date())).json"))
        let old = ((try? fm.contentsOfDirectory(atPath: history.path)) ?? []).sorted().dropLast(48)
        for name in old { try? fm.removeItem(at: history.appendingPathComponent(name)) }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
}

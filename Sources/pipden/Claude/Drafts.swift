import Foundation

/// Text typed into Claude's prompt but not sent would be lost when an update restarts the app. Kept for that moment and typed back in, not sent.
@MainActor
enum Drafts {
    private struct Draft: Codable { var tab: UUID, session: String, text: String }
    private static let file = Files.dir.appendingPathComponent("drafts-update.json")

    /// The text in the input box: between two rules, starting with ❯. Several lines become one, because a line break is sent as Enter. nil if no input box is visible.
    nonisolated static func read(_ screen: String) -> String? {
        let lines = screen.components(separatedBy: "\n")
        for i in lines.indices.dropFirst().reversed() where lines[i].hasPrefix("❯") && lines[i - 1].hasPrefix("───") {
            guard let end = lines[(i + 1)...].firstIndex(where: { $0.hasPrefix("───") }) else { continue }
            let text = ([String(lines[i].dropFirst())] + lines[(i + 1)..<end]).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // Claude's own hint, not something the user typed.
            return text.hasPrefix("Try \"") || text.hasPrefix("Press up to edit") ? "" : text
        }
        return nil
    }

    static func save(_ tabs: [Tab]) {
        let found = tabs.compactMap { t in
            t.claude.flatMap { c in c.agent != .claude ? nil : read(t.view?.readText() ?? "")?.nonEmpty.map { Draft(tab: t.id, session: c.sessionID, text: $0) } }
        }
        // Whatever is still waiting from the last time stays.
        write(found + load().filter { d in !found.contains { $0.tab == d.tab } })
    }

    private static func load() -> [Draft] { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Draft].self, from: $0) } ?? [] }

    private static func write(_ list: [Draft]) {
        guard !list.isEmpty, let data = try? JSONEncoder().encode(list) else { return _ = try? FileManager.default.removeItem(at: file) }
        try? FileManager.default.removeItem(at: file)
        FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])   // people paste secrets into prompts
    }

    /// Once at launch. Waits until each conversation is back and its box is empty twice in a row: the user may already be typing there.
    /// A text leaves the file only when it has been typed back: a Claude may sit at a question for hours first.
    static func restore(_ state: AppState) {
        var left = load(), empty: Set<UUID> = []
        guard !left.isEmpty else { return }
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard !state.quitting else { return timer.invalidate() }
                let before = left.count
                left.removeAll { state.tab($0.tab) == nil }   // closed
                for d in left {
                    guard let t = state.tab(d.tab), let c = t.claude, c.phase == .idle, c.sessionID == d.session, read(t.view?.readText() ?? "") == "" else { empty.remove(d.tab); continue }
                    guard empty.contains(d.tab) else { empty.insert(d.tab); continue }
                    t.view?.type(d.text)
                    left.removeAll { $0.tab == d.tab }
                }
                if left.count != before { write(left) }
                if left.isEmpty { timer.invalidate() }
            }
        }
    }
}

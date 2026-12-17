import AppKit

/// Lets Dot Buddy's pet drop in next to the sidebar character and wave (owner, 2026-12-16). Protocol: docs/visits.md in the dot-buddy repo.
/// The pet knocks; we answer unless a Claude is asking (that has to stay visible) or there is no room. Nothing happens without Dot Buddy.
@MainActor
final class Visits {
    struct Seat { var x: CGFloat, y: CGFloat, friendX: CGFloat }
    private static let id = "io.github.doldoldol21.dot-buddy"
    private let windows: () -> [MainWindow]
    /// The window whose knock we answered. Later steps count only for that one.
    private weak var host: MainWindow?
    /// For testing: the last answer.
    private(set) var answer = ""

    init(windows: @escaping () -> [MainWindow]) {
        self.windows = windows
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(heard), name: .init(Self.id + ".visit"), object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func heard(_ n: Notification) { (n.object as? String).map(take) }

    func take(_ message: String) {
        guard let m = try? JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any], let number = m["window"] as? Int,
              let w = windows().first(where: { $0.window.windowNumber == number }) else { return }
        switch m["step"] as? String {
        case "knock":
            host = nil
            answer = ""
            let width = (m["width"] as? NSNumber)?.doubleValue ?? 0
            guard (1...200).contains(width), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let s = w.sidebar.seat(width) else { return }
            let reply: [String: Any] = ["window": number, "x": s.x, "y": s.y, "friendX": s.friendX, "chara": w.sidebar.charaID]
            guard let data = try? JSONSerialization.data(withJSONObject: reply) else { return }
            host = w
            answer = String(decoding: data, as: UTF8.self)
            DistributedNotificationCenter.default().postNotificationName(.init(Self.id + ".welcome"), object: answer, userInfo: nil, deliverImmediately: true)
        case "hello" where host === w: w.sidebar.greet(twin: m["chara"] as? String == w.sidebar.charaID)
        case "bye" where host === w:
            host = nil
            w.sidebar.greet(twin: nil)
        default: break
        }
    }
}

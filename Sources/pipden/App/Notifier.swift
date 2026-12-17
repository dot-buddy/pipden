import AppKit
import UserNotifications

/// Banners and the dock badge. Clicking a banner opens its tab.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((UUID) -> Void)?
    /// A test run shows no permission dialog and only collects them here.
    private(set) var log: [[String: String]] = []
    private let quiet = Env.isTest

    func start() {
        guard !quiet else { return }
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.requestAuthorization(options: [.alert, .sound, .badge]) { _, err in
            if let err { NSLog("pipden: notification permission %@", "\(err)") }
        }
    }

    func post(title: String, body: String, tab: UUID) {
        log.append(["title": title, "body": body, "tab": tab.uuidString])
        log = log.suffix(50)
        guard !quiet else { return }
        let n = UNMutableNotificationContent()
        n.title = title
        n.body = body
        n.sound = .default
        n.userInfo = ["tab": tab.uuidString]
        n.threadIdentifier = tab.uuidString
        // A newer notification replaces the one from the same tab.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: tab.uuidString, content: n, trigger: nil))
    }

    /// About the app itself, not a tab.
    func post(title: String, body: String) {
        log.append(["title": title, "body": body])
        guard !quiet else { return }
        let n = UNMutableNotificationContent()
        (n.title, n.body) = (title, body)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "app", content: n, trigger: nil))
    }

    func clear(_ tab: UUID) {
        guard !quiet else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [tab.uuidString])
    }

    func badge(_ n: Int) { NSApp.dockTile.badgeLabel = n > 0 ? "\(n)" : nil }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let id = (r.notification.request.content.userInfo["tab"] as? String).flatMap(UUID.init(uuidString:))
        await MainActor.run { if let id { onOpen?(id) } }
    }
}

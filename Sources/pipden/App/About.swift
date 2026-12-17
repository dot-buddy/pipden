import AppKit

/// The About window and the Help menu.
@MainActor
enum About {
    static let home = URL(string: Release.repo)!

    static func show() {
        let text = NSMutableAttributedString(string: L("A terminal for running many Claude Code sessions.") + "\n", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])
        text.append(NSAttributedString(string: home.absoluteString, attributes: [.font: NSFont.systemFont(ofSize: 11), .link: home]))
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        text.addAttribute(.paragraphStyle, value: center, range: NSRange(location: 0, length: text.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: text])
        if !Env.isTest { NSApp.activate() }
    }

    static func licences() {
        guard let file = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt") else { return NSSound.beep() }
        NSWorkspace.shared.open(file)
    }

    static func open(_ path: String) { NSWorkspace.shared.open(home.appendingPathComponent(path)) }
}

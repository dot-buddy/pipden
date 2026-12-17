import AppKit

/// Colours of the window frame (sidebar, tab bar). Values live only in Tokens.swift (Dot Buddy tokens); colours inside the terminal come from config.ghostty.
extension NSColor {
    private static func token(_ key: KeyPath<Palette, TokenColor>) -> NSColor {
        NSColor(name: nil) { a in
            let c = Tokens.palette(dark: a.isDark)[keyPath: key]
            return NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
        }
    }
    static let chrome = token(\.bg), chromeSunk = token(\.surfaceSunk), chromeRaised = token(\.surface), chromeLine = token(\.line)
    static let ink = token(\.ink), inkMuted = token(\.inkMuted), accent = token(\.accent), product = token(\.accent2)
    static let running = token(\.ok), ask = token(\.warn), idle = token(\.inkMuted), danger = token(\.danger)
    static let sub = token(\.series4), shell = token(\.inkMuted)

    /// Colour of a filled bar (usage, context) at this percent.
    static func level(_ percent: Int) -> NSColor { percent >= 85 ? .danger : percent >= 65 ? .ask : .running }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

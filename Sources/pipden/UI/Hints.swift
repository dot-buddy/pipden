import AppKit

/// Shows the number shortcuts while their modifier is held: ⌘ on workspaces, ⌃ on tabs (owner, 2026-12-16).
@MainActor
final class Hints {
    enum Kind {
        case workspaces, tabs
        var sign: String { self == .workspaces ? "⌘" : "⌃" }
        init?(_ flags: NSEvent.ModifierFlags) {
            switch flags.intersection([.command, .control, .option, .shift]) {
            case .command: self = .workspaces
            case .control: self = .tabs
            default: return nil
            }
        }
    }

    /// Long enough that ⌘C and the like never flash it.
    private static let delay = 0.35
    var onChange: ((Kind?) -> Void)?
    private var shown: Kind? { didSet { if shown != oldValue { onChange?(shown) } } }
    private var timer: Timer?
    /// How many workspaces or tabs there are, and how to pick one.
    var count: (Kind) -> Int = { _ in 0 }
    var onNumber: ((Kind, Int) -> Void)?
    /// First digit typed while the modifier is still held: ⌘1 then 2 is the twelfth (owner, 2026-12-16).
    private var first: Int?
    /// The keys held right now. Replaced in tests, which run without the keyboard.
    var pressed: () -> NSEvent.ModifierFlags = { NSApp.isActive ? NSEvent.modifierFlags : [] }

    init() {
        NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in
            let used = MainActor.assumeIsolated {
                guard let self else { return false }
                if e.type == .flagsChanged { self.held(e.modifierFlags); return false }
                return self.take(e)
            }
            return used ? nil : e
        }
    }

    func held(_ flags: NSEvent.ModifierFlags) {
        first = nil
        timer?.invalidate()
        shown = nil
        guard let kind = Kind(flags) else { return }
        timer = .scheduledTimer(withTimeInterval: Self.delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(kind) }
        }
    }

    /// A shortcut pressed right away needs no hint. Once shown it stays, so several numbers can be tried in one hold.
    func typed() { if shown == nil { timer?.invalidate() } }

    func take(_ e: NSEvent) -> Bool {
        typed()
        return digit(e)
    }

    /// The menu handles one digit. This only takes the second one, so ⌘1 never waits. True: the key is used up.
    private func digit(_ e: NSEvent) -> Bool {
        let before = first
        guard NSApp.modalWindow == nil, let kind = Kind(e.modifierFlags), let n = USKeys.character[UInt32(e.keyCode)]?.wholeNumberValue else {
            first = nil
            return false
        }
        // A held key must not turn 1 into 11, or 12 back into 2.
        if e.isARepeat { return true }
        if let before, before * 10 + n <= count(kind) {
            first = nil
            onNumber?(kind, before * 10 + n)
            return true
        }
        first = n > 0 ? n : nil
        return false
    }

    private func show(_ kind: Kind) {
        shown = kind
        // The release goes elsewhere if another app or Spotlight took the keyboard meanwhile, so keep looking at the keys.
        timer = .scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, Kind(self.pressed()) != kind { self.held([]) } }
        }
    }

    /// The text for one item. Two digits reach 99.
    static func text(_ kind: Kind, _ i: Int) -> String? { i < 99 ? "\(kind.sign)\(i + 1)" : nil }

    static func width(_ text: String) -> CGFloat { text.count > 2 ? 32 : 26 }
    static func draw(_ text: String, right: CGFloat, midY: CGFloat) {
        let width = width(text), r = NSRect(x: right - width, y: floor(midY) - 8, width: width, height: 16).insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        NSColor.chrome.setFill()
        shape.fill()
        NSColor.chromeLine.setStroke()
        shape.stroke()
        let s = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.ink])
        let size = s.size()
        s.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
    }
}

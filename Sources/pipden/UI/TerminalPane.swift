import AppKit

/// Terminal, scroll bar and find field.
@MainActor
final class TerminalPane: NSView, NSSearchFieldDelegate {
    let terminal: TerminalView
    private let bar = ScrollKnob()
    private let search = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private let box = NSVisualEffectView()
    private let link = NSTextField(labelWithString: "")
    private var total = 0, current = -1

    init(terminal: TerminalView) {
        self.terminal = terminal
        super.init(frame: terminal.frame)
        box.material = .popover
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.isHidden = true
        search.placeholderString = L("Find")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.focusRingType = .none
        count.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        box.addSubview(search)
        box.addSubview(count)
        link.font = .systemFont(ofSize: 11)
        link.lineBreakMode = .byTruncatingMiddle
        (link.drawsBackground, link.isHidden) = (true, true)
        [terminal, bar, box, link].forEach(addSubview)
        bar.onMove = { [weak terminal] row in terminal?.perform("scroll_to_row:\(row)") }
        terminal.onScroll = { [weak self] in self?.bar.show(total: $0, offset: $1, len: $2) }
        terminal.onLink = { [weak self] in self?.point(at: $0) }
        terminal.onSearch = { [weak self] in self?.handle($0) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        terminal.frame = bounds
        bar.frame = NSRect(x: bounds.width - 10, y: 0, width: 10, height: bounds.height)
        box.frame = NSRect(x: bounds.width - 290, y: bounds.height - 44, width: 274, height: 36)
        search.frame = NSRect(x: 8, y: 6, width: 196, height: 24)
        count.frame = NSRect(x: 206, y: 11, width: 60, height: 14)
    }

    /// Shows where a link really goes, at the bottom left like a browser.
    private func point(at address: String?) {
        link.isHidden = address == nil
        guard let address else { return }
        // No invisible or direction-changing characters: they could make it read as another address.
        link.stringValue = " " + String(String.UnicodeScalarView(address.unicodeScalars.filter { ![.control, .format].contains($0.properties.generalCategory) })) + " "
        link.backgroundColor = .chromeRaised
        link.textColor = .ink
        link.frame = NSRect(x: 0, y: 0, width: min(bounds.width * 0.8, link.intrinsicContentSize.width + 2), height: 18)
    }
    /// For testing.
    var pointing: String? { link.isHidden ? nil : link.stringValue }

    private func handle(_ s: TerminalView.Search) {
        switch s {
        case .start(let needle):
            box.isHidden = false
            if !needle.isEmpty { search.stringValue = needle }
            window?.makeFirstResponder(search)
            // The engine forgot the text when the field was closed, and for ⌘E it only tells us the text.
            if !search.stringValue.isEmpty { terminal.perform("search:\(search.stringValue)") }
        case .end:
            guard !box.isHidden else { return }
            box.isHidden = true
            window?.makeFirstResponder(terminal)
        case .total(let n): total = max(0, n)
        case .selected(let n): current = n
        }
        count.stringValue = search.stringValue.isEmpty ? "" : total == 0 ? L("None") : current >= 0 ? "\(current + 1)/\(total)" : "\(total)"
    }

    var searching: Bool { !box.isHidden }
    /// For testing.
    var barShown: Bool { bar.shown }
    /// For testing.
    var searchLabel: String { count.stringValue }
    func setSearch(_ s: String) {
        search.stringValue = s
        terminal.perform("search:\(s)")
    }

    func controlTextDidChange(_ n: Notification) { terminal.perform("search:\(search.stringValue)") }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(insertNewline(_:)):
            terminal.perform(NSEvent.modifierFlags.contains(.shift) ? "navigate_search:previous" : "navigate_search:next")
        case #selector(cancelOperation(_:)): terminal.perform("end_search")
        default: return false
        }
        return true
    }
}

/// A bar that shows only when there is scrollback. Drag to jump to that line.
@MainActor
private final class ScrollKnob: NSView {
    var onMove: ((Int) -> Void)?
    private var total = 0, offset = 0, len = 0
    private var hover = false { didSet { needsDisplay = true } }
    private var grab: CGFloat?
    private var fade: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        alphaValue = 0
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// For testing.
    var shown: Bool { alphaValue > 0 && knob.height > 0 }

    func show(total: Int, offset: Int, len: Int) {
        guard (total, offset, len) != (self.total, self.offset, self.len) else { return }
        let wasUp = self.offset + self.len < self.total, isUp = offset + len < total
        (self.total, self.offset, self.len) = (total, offset, len)
        if isUp { alphaValue = 1 }
        // Back at the bottom: hide it again.
        if isUp || wasUp { fade?.cancel(); scheduleFade() }
        // Output changes the total all the time; nothing to draw while the bar is invisible.
        if alphaValue > 0 { needsDisplay = true }
    }

    private func scheduleFade() {
        let w = DispatchWorkItem { [weak self] in
            guard let self, !hover, grab == nil, offset + len >= total else { return }
            animator().alphaValue = 0
        }
        fade = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    private var knob: NSRect {
        guard total > len, len > 0 else { return .zero }
        let h = max(28, bounds.height * CGFloat(len) / CGFloat(total))
        return NSRect(x: 2, y: (bounds.height - h) * CGFloat(offset) / CGFloat(total - len), width: 6, height: h)
    }

    override func draw(_ r: NSRect) {
        guard knob.height > 0 else { return }
        NSColor.hex(0x7F7F7F, hover || grab != nil ? 0.8 : 0.45).setFill()
        NSBezierPath(roundedRect: knob.insetBy(dx: hover ? 0 : 1, dy: 1), xRadius: 3, yRadius: 3).fill()
    }

    /// Only the knob takes clicks. The rest of the strip is over text, so the terminal must get them.
    override func hitTest(_ p: NSPoint) -> NSView? { knob.insetBy(dx: -2, dy: 0).contains(convert(p, from: superview)) ? self : nil }
    override func mouseDown(with e: NSEvent) {
        let y = convert(e.locationInWindow, from: nil).y
        grab = knob.contains(NSPoint(x: 4, y: y)) ? y - knob.minY : knob.height / 2
        drag(y)
    }
    override func mouseDragged(with e: NSEvent) { drag(convert(e.locationInWindow, from: nil).y) }
    override func mouseUp(with e: NSEvent) { grab = nil; needsDisplay = true; scheduleFade() }
    private func drag(_ y: CGFloat) {
        guard let grab, bounds.height > knob.height else { return }
        let t = min(1, max(0, (y - grab) / (bounds.height - knob.height)))
        onMove?(Int((t * CGFloat(total - len)).rounded()))
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true; alphaValue = 1 }
    override func mouseExited(with e: NSEvent) { hover = false; scheduleFade() }
}

import AppKit

/// Tabs of the selected workspace. Click to select, drag to reorder, drop on the sidebar to move to that workspace.
@MainActor
final class TabBar: NSView {
    fileprivate let store: Store
    private var items: [TabItem] = []
    var onClose: ((Tab) -> Void)?
    var onRename: ((Tab) -> Void)?
    /// A tab dragged over the terminal: true while it would be dropped there.
    var onStage: ((Tab, NSEvent) -> Bool)?
    /// Dropped (nil: the drag stopped): true if it went beside the other tab.
    var onStageDrop: ((Tab?) -> Bool)?
    /// The tab on screen before a tab was pressed. A tab dropped on the terminal goes beside it.
    fileprivate(set) weak var pressedFrom: Tab?
    weak var sidebar: Sidebar?
    /// The tab that follows the hand over the sidebar.
    private var ghost: TabItem?
    /// Space before the first tab.
    var lead: CGFloat = 8 { didSet { if lead != oldValue { needsLayout = true } } }
    /// Kept empty at the right end, so there is always a place to grab the window (owner, 2026-12-16).
    private static let handle: CGFloat = 80
    private let plus = NSButton()

    init(store: Store) {
        self.store = store
        super.init(frame: .zero)
        plus.isBordered = false
        plus.image = NSImage(systemSymbolName: "plus", accessibilityDescription: L("New Tab"))
        plus.contentTintColor = .inkMuted
        plus.refusesFirstResponder = true
        plus.target = self
        plus.action = #selector(add)
        addSubview(plus)
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    /// The selected tab uses the terminal's background so the two look connected.
    var paper = NSColor.chromeRaised { didSet { items.forEach { $0.repaint() } } }

    override func draw(_ r: NSRect) {
        NSColor.chrome.setFill()
        bounds.fill()
        NSColor.chromeLine.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    // Dragging an empty area moves the window. Dragging a tab only ever moves the tab (owner, 2026-12-15).
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { window?.titlebarPress(e) }

    /// For testing: where the tabs are, in window coordinates.
    var itemFrames: [NSRect] { items.map { $0.convert($0.bounds, to: nil) } }

    private var tabWidth: CGFloat { min(220, max(36, (bounds.width - lead - 24 - Self.handle) / CGFloat(max(1, items.count)))) }

    @objc private func add() { if let ws = store.selected { store.newTab(in: ws) } }

    /// Number shortcuts are shown on the tabs.
    var hinting = false { didSet { if hinting != oldValue { reload() } } }

    func reload() {
        let tabs = store.selected?.tabs ?? []
        // The dragged tab was closed or the workspace changed. Stop dragging.
        if let i = items.firstIndex(where: \.dragging), tabs[safe: i] !== items[i].held {
            items[i].letGo()
            _ = sidebar?.endCarry()
            _ = onStageDrop?(nil)
            dropGhost()
        }
        while items.count > tabs.count { items.removeLast().removeFromSuperview() }
        while items.count < tabs.count {
            let v = TabItem(bar: self)
            items.append(v)
            addSubview(v)
        }
        let shown = store.selected?.selectedTab, beside = shown.flatMap { store.selected?.partner(of: $0) }
        for (i, (v, t)) in zip(items, tabs).enumerated() {
            v.hint = hinting ? Hints.text(.tabs, i) : nil
            v.show(t, selected: t === shown, beside: t === beside)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !items.isEmpty else { return }
        let w = tabWidth
        // Leave it alone if its place is the same, or a sliding tab would stop.
        for (i, v) in items.enumerated() where !v.dragging && v.slot != slot(i) {
            v.slot = slot(i)
            v.frame = v.slot
        }
        plus.frame = NSRect(x: lead + CGFloat(items.count) * w + 2, y: 12, width: 20, height: 18)
    }

    private func slot(_ i: Int) -> NSRect {
        NSRect(x: lead + CGFloat(i) * tabWidth, y: 6, width: tabWidth - 4, height: bounds.height - 5)
    }

    private func slide(done: (@MainActor () -> Void)? = nil) {
        Motion.run {
            for (i, v) in items.enumerated() where !v.dragging {
                v.slot = slot(i)
                v.frame = v.slot
            }
        } done: { done?() }
    }

    fileprivate func pick(_ t: Tab) { store.select(t) }

    /// Swap when the middle of the dragged tab passes into a neighbour's place.
    fileprivate func dragged(_ v: TabItem) {
        guard let ws = store.selected, let t = v.tab, let i = items.firstIndex(where: { $0 === v }), !items.isEmpty else { return }
        let w = tabWidth
        let to = min(max(0, Int((v.frame.midX - lead) / w)), items.count - 1)
        guard to != i else { return }
        let went = store.move(t, in: ws, to: to)
        guard went >= 0, went != i else { return }
        items.insert(items.remove(at: i), at: went)
        slide()
    }

    /// Over the sidebar: pick the receiving workspace there and return true. Only a faint gap stays in the tab bar.
    fileprivate func carry(_ v: TabItem, _ e: NSEvent) -> Bool {
        guard let t = v.tab, let sidebar, let root = window?.contentView, let i = items.firstIndex(where: { $0 === v }) else { return false }
        // Over the sidebar, the point is outside the terminal, which then lets go.
        let overSidebar = sidebar.carry(t, e), overStage = onStage?(t, e) ?? false
        guard overSidebar || overStage else {
            dropGhost()
            v.alphaValue = 1
            return false
        }
        if ghost == nil {
            let g = TabItem(bar: self)
            g.lift()
            g.show(t, selected: true)
            root.addSubview(g)
            ghost = g
            v.alphaValue = 0.35
            Motion.run { v.frame = slot(i) }
        }
        let p = root.convert(e.locationInWindow, from: nil)
        ghost?.frame = NSRect(x: p.x + 10, y: p.y + 8, width: min(170, v.frame.width), height: v.frame.height)
        return true
    }

    fileprivate func dropped(_ v: TabItem, _ held: Tab?) {
        v.alphaValue = 1
        let target = sidebar?.endCarry()
        let beside = onStageDrop?(held === v.tab ? held : nil) ?? false
        dropGhost()
        if !beside, let held, held === v.tab, let target { store.move(held, to: target) }
        slide()
    }

    private func dropGhost() {
        guard let g = ghost else { return }
        ghost = nil
        Motion.run(0.15) { g.alphaValue = 0 } done: { g.removeFromSuperview() }
    }

    fileprivate func menu(for t: Tab) -> NSMenu {
        let m = NSMenu()
        m.addItem(ActionItem(L("Rename")) { [weak self] in self?.onRename?(t) })
        if t.customName != nil { m.addItem(ActionItem(L("Use Automatic Name")) { [weak self] in self?.store.rename(t, nil) }) }
        m.addItem(ActionItem(t.unread ? L("Mark as Read") : L("Mark as Unread")) { [weak self] in self?.store.setUnread(t, !t.unread) })
        if let ws = store.workspace(of: t) {
            if ws.partner(of: t) != nil {
                m.addItem(ActionItem(L("Unsplit")) { [weak self] in self?.store.separate(t) })
            } else if let shown = store.selected?.selectedTab, shown !== t, ws === store.selected, ws.partner(of: shown) == nil {
                m.addItem(ActionItem(L("Show Beside \(shown.name)")) { [weak self] in self?.store.pair(t, beside: shown, on: .right) })
            }
        }
        let others = store.workspaces.filter { $0 !== store.workspace(of: t) }
        if !others.isEmpty {
            let to = NSMenu(), item = NSMenuItem(title: L("Move to Workspace"), action: nil, keyEquivalent: "")
            for ws in others { to.addItem(ActionItem(ws.name) { [weak self] in self?.store.move(t, to: ws) }) }
            item.submenu = to
            m.addItem(item)
        }
        m.addItem(.separator())
        m.addItem(ActionItem(L("Close")) { [weak self] in self?.onClose?(t) })
        return m
    }
}

@MainActor
final class TabItem: NSView {
    private weak var bar: TabBar?
    private(set) weak var tab: Tab?
    private let label = NSTextField(labelWithString: "")
    private let close = NSButton()
    private var selected = false
    /// Shown beside the selected tab.
    private var beside = false
    private var hover = false { didSet { refresh() } }
    private(set) var dragging = false
    /// Takes the place of the state square and the close button.
    fileprivate var hint: String?
    /// The place it was last given.
    fileprivate var slot = NSRect.zero
    private var grab: CGFloat = 0, floating = false
    /// The pressed tab. If this item becomes another tab during the drag, we lost it.
    fileprivate weak var held: Tab?

    init(bar: TabBar) {
        self.bar = bar
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        close.isBordered = false
        close.title = "✕"
        close.font = .systemFont(ofSize: 9, weight: .semibold)
        close.refusesFirstResponder = true
        close.target = self
        close.action = #selector(doClose)
        [label, close].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilitySubrole(.tabButtonSubrole)
        close.setAccessibilityLabel(L("Close Tab"))
    }
    override func accessibilityPerformPress() -> Bool {
        guard let tab else { return false }
        bar?.store.select(tab)
        return true
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard !floating, let v = super.hitTest(p) else { return nil }
        return v === close ? close : self
    }

    func show(_ t: Tab, selected: Bool, beside: Bool = false) {
        tab = t
        self.selected = selected
        self.beside = beside
        label.stringValue = t.name
        // For a path, the last folder has to stay visible.
        label.lineBreakMode = t.name.contains("/") && ["/", "~", "…", "."].contains(t.name.prefix(1)) ? .byTruncatingHead : .byTruncatingTail
        toolTip = ([t.name] + [(t.subagents, "Sub"), (t.shells, "BG")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }).joined(separator: "\n")
        let state = t.claude.map { $0.phase == .ask ? L("asking") : $0.phase == .running ? L("running") : L("idle") }
        setAccessibilityLabel([t.name, state, t.unread ? L("unread") : nil].compactMap { $0 }.joined(separator: ", "))
        setAccessibilityValue(selected)
        refresh()
    }

    fileprivate func repaint() { refresh() }

    private func refresh() {
        // A tab that is asking gets a yellow name too. The small square alone is easy to miss.
        label.textColor = tab?.claude?.phase == .ask ? .ask : selected || beside ? .ink : .inkMuted
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = floating ? NSColor.chromeRaised.cgColor : selected || beside ? bar?.paper.cgColor : hover ? NSColor.chromeRaised.cgColor : nil
            layer?.borderColor = NSColor.chromeLine.cgColor
            layer?.borderWidth = selected || beside || floating ? 1 : 0
        }
        close.isHidden = !hover || hint != nil
        needsLayout = true
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    fileprivate func letGo() {
        (dragging, held, slot, alphaValue) = (false, nil, .zero, 1)
    }

    /// Makes it look like a tab held in the hand.
    fileprivate func lift() {
        floating = true
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        floatShadow()
    }

    /// Square at the right end, the first that applies: unread, asking, working, subagents, background commands (owner, 2026-12-16). None when idle.
    private var mark: NSColor? {
        guard let tab else { return nil }
        return tab.unread ? .accent : tab.claude?.phase == .ask ? .ask : tab.claude?.phase == .running ? .running
            : tab.subagents > 0 ? .sub : tab.shells > 0 ? .shell : nil
    }

    private var agent: ClaudeState.Agent? { tab?.claude?.agent }
    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private var markWidth: CGFloat { agent.map { AgentMark.width($0, dark: dark, scale: window?.backingScaleFactor ?? 2) } ?? 0 }

    override func layout() {
        super.layout()
        let w = markWidth, x: CGFloat = 10 + (w > 0 ? w + 5 : 0)
        label.frame = NSRect(x: x, y: (bounds.height - 16) / 2, width: max(0, bounds.width - x - (hint.map { Hints.width($0) + 10 } ?? (hover ? 24 : mark != nil ? 20 : 8))), height: 16)
        close.frame = NSRect(x: bounds.width - 21, y: (bounds.height - 16) / 2, width: 16, height: 16)
    }

    override func draw(_ r: NSRect) {
        NSColor.accent.setFill()
        if selected, !floating { NSRect(x: 6, y: 0, width: bounds.width - 12, height: 2).fill() }
        if let agent {
            AgentMark.draw(agent, x: 10, midY: bounds.midY, dark: dark, scale: window?.backingScaleFactor ?? 2, color: selected || beside ? .ink : .inkMuted)
        }
        if let hint { return Hints.draw(hint, right: bounds.width - 7, midY: bounds.midY) }
        if let mark, !hover {
            mark.setFill()
            NSRect(x: bounds.width - 15, y: floor(bounds.midY) - 3, width: 6, height: 6).fill()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    @objc private func doClose() { if let tab { bar?.onClose?(tab) } }

    override func mouseDown(with e: NSEvent) {
        guard let tab else { return }
        if e.clickCount == 2 { bar?.onRename?(tab); return }
        bar?.pressedFrom = bar?.store.selected?.selectedTab
        bar?.pick(tab)
        held = tab
        grab = convert(e.locationInWindow, from: nil).x
    }
    override func mouseDragged(with e: NSEvent) {
        guard let bar, let held, held === tab else { return }
        let x = bar.convert(e.locationInWindow, from: nil).x - grab
        if !dragging, abs(x - frame.minX) < 4 { return }
        dragging = true
        if bar.carry(self, e) { return }
        setFrameOrigin(NSPoint(x: min(max(bar.lead, x), bar.bounds.width - frame.width), y: frame.minY))
        bar.dragged(self)
    }
    override func mouseUp(with e: NSEvent) {
        guard dragging else { return }
        dragging = false
        bar?.dropped(self, held)
    }
    override func otherMouseUp(with e: NSEvent) { if e.buttonNumber == 2 { doClose() } }
    override func menu(for event: NSEvent) -> NSMenu? { tab.flatMap { bar?.menu(for: $0) } }
}

/// What tells a Claude tab from a Codex one, in front of its name, always there while one runs so names do not move when the other kind
/// opens. The tools' own logos (logos/), drawn as they are, or the Dot Buddy icons (art/agent-*.json) in the color of names (Settings).
@MainActor
enum AgentMark {
    /// Dot Buddy icons instead of the logos. Set by `AppState`.
    static var dots = false
    /// Height of a logo. The files are 42px, 14pt at 3x.
    static let height: CGFloat = 14
    private static let art: [ClaudeState.Agent: CGImage] = Dictionary(uniqueKeysWithValues: [ClaudeState.Agent.claude, .codex].compactMap { a in
        DotArt.named("agent-\(a.rawValue)")?.frames.first.map { (a, $0) }
    })
    private static let logos: [String: NSImage] = Dictionary(uniqueKeysWithValues: ["claude", "codex", "codex-dark"].compactMap { name in
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "logos").flatMap(NSImage.init(contentsOf:)).map { (name, $0) }
    })

    /// The logo, unless the Dot Buddy icons are chosen. Codex has a light one for the dark appearance.
    static func logo(_ a: ClaudeState.Agent, dark: Bool) -> NSImage? {
        dots ? nil : (dark ? logos[a.rawValue + "-dark"] : nil) ?? logos[a.rawValue]
    }

    /// One dot is 1.5pt, as in the top bar's character, where that lands on screen pixels.
    private static func dot(_ scale: CGFloat) -> CGFloat { scale >= 2 ? 1.5 : 1 }

    static func width(_ a: ClaudeState.Agent, dark: Bool, scale: CGFloat) -> CGFloat {
        if let p = logo(a, dark: dark), p.size.height > 0 { return (height * p.size.width / p.size.height).rounded() }
        return art[a].map { CGFloat($0.width) * dot(scale) } ?? 0
    }

    /// In a flipped view.
    static func draw(_ a: ClaudeState.Agent, x: CGFloat, midY: CGFloat, dark: Bool, scale: CGFloat, color: NSColor) {
        if let p = logo(a, dark: dark) {
            p.draw(in: NSRect(x: x, y: (midY - height / 2).rounded(.down), width: width(a, dark: dark, scale: scale), height: height), from: .zero,
                   operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            return
        }
        guard let art = art[a], let ctx = NSGraphicsContext.current?.cgContext else { return }
        let side = CGFloat(art.width) * dot(scale), box = CGRect(x: x, y: (midY - side / 2).rounded(.down), width: side, height: side)
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.beginTransparencyLayer(in: box, auxiliaryInfo: nil)
        ctx.translateBy(x: 0, y: box.maxY + box.minY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(art, in: box)
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(color.cgColor)
        ctx.fill(box)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}

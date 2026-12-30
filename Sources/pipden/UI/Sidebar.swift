import AppKit

extension NSColor {
    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
    }
    static func hex(_ s: String?) -> NSColor? {
        guard let s, let v = UInt32(s.replacingOccurrences(of: "#", with: ""), radix: 16) else { return nil }
        return .hex(v)
    }
}

extension Label {
    var color: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        }
    }
    var title: String {
        switch self {
        case .red: L("Red")
        case .orange: L("Orange")
        case .yellow: L("Yellow")
        case .green: L("Green")
        case .teal: L("Teal")
        case .blue: L("Blue")
        case .purple: L("Purple")
        case .pink: L("Pink")
        }
    }
}

extension NSWindow {
    /// The title bar area was pressed: dragging moves the window, a double click does what System Settings says (zoom by default).
    func titlebarPress(_ e: NSEvent) {
        guard e.clickCount == 2 else {
            isMovable = true
            performDrag(with: e)
            isMovable = false
            return
        }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "None": break
        case "Minimize": performMiniaturize(nil)
        default: performZoom(nil)
        }
    }
}

/// Workspace list on the left, Claude usage below.
@MainActor
final class Sidebar: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let store: Store
    private let table = SidebarTable()
    private let footer = UsageView(), den = PipDen(), bubble = UpdateBubble()
    /// No usage, no room for it: the numbers only exist when a Claude hook writes them. A gap stays, or the character's feet touch the window's edge.
    private static let noUsage: CGFloat = 8
    private lazy var footerHeight = footer.heightAnchor.constraint(equalToConstant: Self.noUsage)
    private let scroll = NSScrollView()
    private lazy var bubbleHeight = bubble.heightAnchor.constraint(equalToConstant: 0)
    private lazy var listBottom = scroll.bottomAnchor.constraint(equalTo: bubble.topAnchor)
    private lazy var bubbleBottom = bubble.bottomAnchor.constraint(equalTo: den.topAnchor)
    private var shown: [UUID] = []
    /// The selection the list was last scrolled to. Only a change scrolls, so the user can look around.
    private var followed: UUID?
    /// Rows are still sliding, so their places are not final. `missed`: a scroll happened meanwhile and is repeated at the end.
    private var sliding = 0, missed = false
    /// The row being dragged. A copy follows the hand; the row in the list stays as a gap.
    private var lifted: (ws: Workspace, view: WorkspaceRow, grab: CGFloat)?
    /// The row that would receive a dragged tab.
    private var dropID: UUID?
    private var scroller: Timer?
    /// The row whose × was clicked once and now shows "Close". It goes back to × after a few seconds, or when anything else is clicked or typed.
    private var armed: UUID? { didSet { if armed != oldValue { watchArmed() } } }
    private var disarm: (timer: Timer, events: Any, app: NSObjectProtocol)?
    static var armedFor: TimeInterval = 4
    var onFocusTerminal: (() -> Void)?
    /// Character chosen in settings.
    var chara: () -> String? = { nil }
    /// Whether × needs a second click to close.
    var mustAsk: ((Workspace) -> Bool)?
    /// Close from the menu. Asks if there is something to ask about.
    var onClose: ((Workspace) -> Void)?

    init(store: Store) {
        self.store = store
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.refusesFirstResponder = true
        table.addTableColumn(NSTableColumn(identifier: .init("ws")))
        table.dataSource = self
        table.delegate = self
        table.onPress = { [weak self] in self?.pressed($0, $1) }
        table.onLift = { [weak self] in self?.lift($0, $1) }
        table.onDrag = { [weak self] in self?.drag($0) }
        table.onDrop = { [weak self] in self?.drop() }
        table.menu = NSMenu()
        table.menu?.delegate = self
        scroll.documentView = table
        for v in [scroll, den, footer, bubble] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 40),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            listBottom,
            bubble.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), bubble.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            bubbleHeight, bubbleBottom,
            den.leadingAnchor.constraint(equalTo: leadingAnchor), den.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            den.bottomAnchor.constraint(equalTo: footer.topAnchor), den.heightAnchor.constraint(equalToConstant: PipDen.height),
            footer.leadingAnchor.constraint(equalTo: leadingAnchor), footer.trailingAnchor.constraint(equalTo: trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor), footerHeight,
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ r: NSRect) {
        NSColor.chromeSunk.setFill()
        bounds.fill()
        NSColor.chromeLine.setFill()
        NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill()
    }

    // The top strip with the traffic lights is the title bar.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        return convert(p, from: superview).y > bounds.height - 40 ? self : v
    }
    override func mouseDown(with e: NSEvent) {
        if convert(e.locationInWindow, from: nil).y > bounds.height - 40 { window?.titlebarPress(e) }
    }

    /// Number shortcuts are shown on the rows.
    var hinting = false { didSet { if hinting != oldValue { reload() } } }

    func reload() {
        den.show(store.allTabs.compactMap { $0.claude?.phase })
        placeBubble()   // another character, another height
        let ids = store.workspaces.map(\.id)
        if let a = armed, !ids.contains(a) || store.workspace(a).map({ mustAsk?($0) != true }) == true { armed = nil }
        if let l = lifted, !ids.contains(l.ws.id) { settle() }
        if ids != shown { sync(ids) }
        for i in ids.indices {
            (table.view(atColumn: 0, row: i, makeIfNecessary: false) as? WorkspaceRow).map { fill($0, store.workspaces[i]) }
        }
        if let l = lifted {
            l.view.frame.size.height = height(l.ws)
            fill(l.view, l.ws)
        }
        let resized = IndexSet(ids.indices.filter { table.rect(ofRow: $0).height - 2 != height(store.workspaces[$0]) })
        // Change heights at once. Animating them during a slide leaves rows stuck at an in-between size.
        if !resized.isEmpty { Motion.run(0) { table.noteHeightOfRows(withIndexesChanged: resized) } }
        if lifted == nil, table.window != nil, let id = store.selected?.id, id != followed, let row = ids.firstIndex(of: id) {
            (followed, missed) = (id, sliding > 0)
            layoutSubtreeIfNeeded()
            table.scrollRowToVisible(row)
        }
    }

    /// Moves only the rows that changed: removed rows fade out, new ones fade in, the rest slide.
    private func sync(_ ids: [UUID]) {
        guard !shown.isEmpty else {
            shown = ids
            return table.reloadData()
        }
        sliding += 1
        Motion.run(0.2, {
            table.beginUpdates()
            for i in shown.indices.reversed() where !ids.contains(shown[i]) {
                shown.remove(at: i)
                table.removeRows(at: [i], withAnimation: .effectFade)
            }
            for (i, id) in ids.enumerated() {
                if let from = shown.firstIndex(of: id) {
                    guard from != i else { continue }
                    shown.insert(shown.remove(at: from), at: i)
                    table.moveRow(at: from, to: i)
                } else {
                    shown.insert(id, at: i)
                    table.insertRows(at: [i], withAnimation: .effectFade)
                }
            }
            table.endUpdates()
        }, done: { [weak self] in
            guard let self else { return }
            sliding -= 1
            guard sliding == 0, missed else { return }
            missed = false
            if let row = followed.flatMap({ self.shown.firstIndex(of: $0) }) { table.scrollRowToVisible(row) }
        })
    }

    /// One block per tool that has numbers, Claude first.
    func show(_ usages: [Usage]) {
        guard footer.usages != usages else { return }
        footer.usages = usages
        footerHeight.constant = Self.noUsage + CGFloat(usages.count) * UsageView.block
    }
    var usages: [Usage] { footer.usages }
    func show(_ account: StatusLine.Account?) { if footer.account != account { footer.account = account } }
    /// Reads the chosen character again.
    func dress() {
        den.wear(Chara.pick(chara()))
        placeBubble()
    }

    /// A new version of pipden that can be installed. The character says so.
    func show(update version: String?) {
        guard bubble.version != version else { return }
        bubble.version = version
        placeBubble()
    }
    var onUpdate: (() -> Void)? { get { bubble.onPress } set { bubble.onPress = newValue } }
    /// For testing.
    var showsSelected: Bool { store.selected.flatMap { shown.firstIndex(of: $0.id) }.map { table.visibleRect.contains(table.rect(ofRow: $0)) } ?? false }
    var updateButton: NSButton? { bubble.isHidden ? nil : bubble }
    private func placeBubble() {
        let on = !bubble.isHidden, height = on ? UpdateBubble.height : 0, bottom = on ? max(0, den.headroom - 3) : 0
        guard bubbleHeight.constant != height || bubbleBottom.constant != bottom else { return }
        // A list scrolled to its end stays there, or the bubble would cover the last row.
        let atEnd = table.visibleRect.maxY >= table.bounds.maxY - 1
        (bubbleHeight.constant, bubbleBottom.constant, listBottom.constant) = (height, bottom, on ? -6 : 0)
        guard atEnd, table.numberOfRows > 0 else { return }
        layoutSubtreeIfNeeded()
        table.scrollRowToVisible(table.numberOfRows - 1)
    }

    // A visitor (`Visits`). It stands on the line above the usage, at its right end.
    var charaID: String { den.charaID }
    func greet(twin: Bool?) { den.greet(twin: twin) }
    func seat(_ width: CGFloat) -> Visits.Seat? {
        guard let window, !isHiddenOrHasHiddenAncestor, let free = den.freeFrom else { return nil }
        let x = footer.frame.maxX - 10 - 4 - width / 2
        guard x - width / 2 >= free + 4 else { return nil }
        let feet = window.convertPoint(toScreen: den.convert(NSPoint(x: x, y: den.bounds.height), to: nil))
        let friend = window.convertPoint(toScreen: den.convert(NSPoint(x: PipDen.foot, y: 0), to: nil))
        return .init(x: feet.x, y: feet.y, friendX: friend.x)
    }

    private func fill(_ row: WorkspaceRow, _ ws: Workspace) {
        row.hint = hinting ? store.workspaces.firstIndex { $0 === ws }.flatMap { Hints.text(.workspaces, $0) } : nil
        row.show(ws, selected: ws === store.selected, armed: armed == ws.id, drop: dropID == ws.id)
        row.alphaValue = lifted?.ws === ws && row !== lifted?.view ? 0 : 1
        row.onClose = { [weak self, weak ws] in if let ws { self?.close(ws) } }
    }

    private func watchArmed() {
        if let d = disarm {
            d.timer.invalidate()
            NSEvent.removeMonitor(d.events)
            NotificationCenter.default.removeObserver(d.app)
            disarm = nil
        }
        guard armed != nil else { return }
        let back = { [weak self] in
            guard let self, armed != nil else { return }
            armed = nil
            reload()
        }
        let timer = Timer.scheduledTimer(withTimeInterval: Self.armedFor, repeats: false) { _ in MainActor.assumeIsolated(back) }
        let events = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] e in
            MainActor.assumeIsolated {
                // The second click on "Close" itself closes; anything else puts × back.
                let v = e.window?.contentView?.superview?.hitTest(e.locationInWindow)
                if e.type != .leftMouseDown || !(self?.isArmedButton(v) ?? false) { back() }
            }
            return e
        }
        let app = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated(back) }
        disarm = (timer, events as Any, app)
    }

    private func isArmedButton(_ v: NSView?) -> Bool {
        guard let v, let i = store.workspaces.firstIndex(where: { $0.id == armed }) else { return false }
        return (table.view(atColumn: 0, row: i, makeIfNecessary: false) as? WorkspaceRow)?.isCloseButton(v) == true
    }

    /// For tests: the name on the row that shows "Close", and a click on a row's × .
    var armedName: String { armed.flatMap { store.workspace($0)?.name } ?? "" }
    func pressClose(_ ws: Workspace) { close(ws) }

    private func close(_ ws: Workspace) {
        if armed == ws.id || mustAsk?(ws) != true {
            armed = nil
            store.close(ws)
        } else {
            armed = ws.id
            reload()
        }
    }

    private func height(_ ws: Workspace) -> CGFloat {
        let lines = (WorkspaceRow.news(ws).isEmpty ? 0 : 1) + (ws.noteLine.isEmpty ? 0 : 1)
        return lines == 0 ? 32 : CGFloat(30 + lines * 15)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }
    func tableView(_ t: NSTableView, heightOfRow row: Int) -> CGFloat { store.workspaces[safe: row].map(height) ?? 32 }
    func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ t: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        guard let ws = store.workspaces[safe: row] else { return nil }
        let v = WorkspaceRow()
        fill(v, ws)
        return v
    }

    private func pressed(_ row: Int, _ count: Int) {
        settle()
        guard let ws = store.workspaces[safe: row] else { return }
        armed = nil
        if count == 2 { rename(ws) } else { store.select(ws) }
    }

    // MARK: Dragging to reorder

    private func lift(_ row: Int, _ e: NSEvent) {
        settle()
        guard let ws = store.workspaces[safe: row] else { return }
        let v = WorkspaceRow()
        v.frame = convert(table.frameOfCell(atColumn: 0, row: row), from: table)
        v.lifted = true
        lifted = (ws, v, convert(e.locationInWindow, from: nil).y - v.frame.minY)
        addSubview(v)
        reload()
    }

    /// Swap when the edge of the lifted row passes the middle of its neighbour.
    private func drag(_ e: NSEvent) {
        guard let l = lifted, let from = store.workspaces.firstIndex(where: { $0 === l.ws }) else { return }
        let area = scroll.frame, y = convert(e.locationInWindow, from: nil).y - l.grab
        l.view.setFrameOrigin(NSPoint(x: l.view.frame.minX, y: max(area.minY, min(y, area.maxY - l.view.frame.height))))
        let f = table.convert(l.view.frame, from: self)
        var to = from
        while to + 1 < shown.count, f.maxY > table.rect(ofRow: to + 1).midY { to += 1 }
        if to == from { while to > 0, f.minY < table.rect(ofRow: to - 1).midY { to -= 1 } }
        if to != from {
            store.move(l.ws, to: to)
            reload()
        }
        keepScrolling(e) { [weak self] in self?.drag($0) }
    }

    private func drop() {
        keepScrolling(nil)
        guard let l = lifted, let i = store.workspaces.firstIndex(where: { $0 === l.ws }) else { return settle() }
        let home = convert(table.frameOfCell(atColumn: 0, row: i), from: table)
        Motion.run(0.16) { l.view.frame = home } done: { [weak self] in if self?.lifted?.view === l.view { self?.settle() } }
    }

    private func settle() {
        guard let l = lifted else { return }
        keepScrolling(nil)
        lifted = nil
        l.view.removeFromSuperview()
        reload()
    }

    /// Keep scrolling while the pointer rests above or below the list.
    private func keepScrolling(_ e: NSEvent?, _ again: ((NSEvent) -> Void)? = nil) {
        scroller?.invalidate()
        scroller = nil
        guard let e, !table.visibleRect.insetBy(dx: -1000, dy: 0).contains(table.convert(e.locationInWindow, from: nil)) else { return }
        let timer = Timer(timeInterval: 0.04, target: self, selector: #selector(scrollMore(_:)), userInfo: (e, again), repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        scroller = timer
    }

    @objc private func scrollMore(_ t: Timer) {
        guard let (e, again) = t.userInfo as? (NSEvent, ((NSEvent) -> Void)?) else { return }
        if table.autoscroll(with: e) { again?(e) }
    }

    // MARK: Receiving a dragged tab

    /// While a tab is being carried. false if it is not over the sidebar.
    func carry(_ tab: Tab, _ e: NSEvent) -> Bool {
        let inside = !isHidden && bounds.contains(convert(e.locationInWindow, from: nil))
        let p = table.convert(e.locationInWindow, from: nil)
        let ws = inside && table.visibleRect.contains(p) ? store.workspaces[safe: table.row(at: p)] : nil
        let id = ws.flatMap { $0 === store.workspace(of: tab) ? nil : $0.id }
        if id != dropID {
            dropID = id
            reload()
        }
        keepScrolling(inside ? e : nil) { [weak self, weak tab] in if let tab { _ = self?.carry(tab, $0) } }
        return inside
    }

    /// Dropped. Returns the receiving workspace, if any.
    func endCarry() -> Workspace? {
        keepScrolling(nil)
        defer { dropID = nil; reload() }
        return dropID.flatMap(store.workspace)
    }

    /// Renames in place. Enter or clicking elsewhere confirms, Esc cancels, empty goes back to the automatic name.
    func rename(_ ws: Workspace) {
        guard let i = store.workspaces.firstIndex(where: { $0 === ws }) else { return }
        // Typing into a hidden field would look like lost keys.
        if store.sidebarHidden {
            store.sidebarHidden = false
            superview?.needsLayout = true
            superview?.layoutSubtreeIfNeeded()
        }
        table.scrollRowToVisible(i)
        guard let row = table.view(atColumn: 0, row: i, makeIfNecessary: true) as? WorkspaceRow else { return }
        let before = ws.name
        row.edit(before) { [weak self] name in
            // If nothing was changed, keep the automatic name.
            if let name, name != before { self?.store.rename(ws, name) }
            self?.reload()
            // Wait until the text field has stepped back, or the focus does not stay in the terminal.
            DispatchQueue.main.async { self?.onFocusTerminal?() }
        }
    }

    // MARK: Right click

    /// One row of colours. Choosing the active colour again removes it.
    private func palette(_ ws: Workspace) -> NSMenuItem {
        let all = Label.allCases
        let m = NSMenu.palette(colors: all.map(\.color), titles: all.map(\.title)) { [weak self, weak ws] m in
            guard let self, let ws else { return }
            let picked = m.selectedItems.map { all[m.index(of: $0)] }
            store.setLabel(ws, picked.first { $0 != ws.label })
        }
        m.selectionMode = .selectAny
        if let l = ws.label, let i = all.firstIndex(of: l) { m.selectedItems = [m.items[i]] }
        let item = NSMenuItem(title: L("Color"), action: nil, keyEquivalent: "")
        item.submenu = m
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let ws = store.workspaces[safe: table.clickedRow], let i = store.workspaces.firstIndex(where: { $0 === ws }) else { return }
        func add(_ title: String, _ run: @escaping () -> Void) { menu.addItem(ActionItem(title, run)) }
        add(L("Rename")) { [weak self] in self?.rename(ws) }
        if ws.customName != nil { add(L("Use Automatic Name")) { [weak self] in self?.store.rename(ws, nil) } }
        add(ws.unread ? L("Mark as Read") : L("Mark as Unread")) { [weak self] in
            let on = !ws.unread
            if on { ws.selectedTab.map { self?.store.setUnread($0, true) } } else { ws.tabs.forEach { self?.store.setUnread($0, false) } }
        }
        menu.addItem(.separator())
        menu.addItem(palette(ws))
        menu.addItem(.separator())
        if i > 0 {
            add(L("Move to Top")) { [weak self] in self?.store.move(ws, to: 0) }
            add(L("Move Up")) { [weak self] in self?.store.move(ws, to: i - 1) }
        }
        if i < store.workspaces.count - 1 { add(L("Move Down")) { [weak self] in self?.store.move(ws, to: i + 1) } }
        menu.addItem(.separator())
        add(L("Close")) { [weak self] in self?.onClose?(ws) }
    }
}

/// A table that only handles pressing and dragging rows.
private final class SidebarTable: NSTableView {
    var onPress: ((_ row: Int, _ clicks: Int) -> Void)?
    var onLift: ((_ row: Int, _ press: NSEvent) -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    var onDrop: (() -> Void)?
    private var press: (row: Int, event: NSEvent)?, moving = false

    override func mouseDown(with e: NSEvent) {
        // If a name is being edited, confirm it first.
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
        let p = convert(e.locationInWindow, from: nil), r = row(at: p)
        guard r >= 0 else { return }
        (press, moving) = (e.clickCount == 1 ? (r, e) : nil, false)
        onPress?(r, e.clickCount)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let press else { return }
        if !moving {
            guard abs(e.locationInWindow.y - press.event.locationInWindow.y) >= 4 else { return }
            moving = true
            onLift?(press.row, press.event)
        }
        onDrag?(e)
    }
    override func mouseUp(with e: NSEvent) {
        if moving { onDrop?() }
        (press, moving) = (nil, false)
    }
    override var mouseDownCanMoveWindow: Bool { false }
    /// One click selects even when coming from another app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ActionItem: NSMenuItem, NSMenuItemValidation {
    private let run: () -> Void
    /// For on/off items: whether it is on now.
    var isOn: (() -> Bool)?
    /// For items whose title changes.
    var name: (() -> String)?
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let isOn { state = isOn() ? .on : .off }
        if let name { title = name() }
        return true
    }
    init(_ title: String, key: String = "", mods: NSEvent.ModifierFlags = .command, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = mods
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }

    /// Finds the menu action for this key (see `NSEvent.shortcut`).
    static func find(_ e: NSEvent) -> ActionItem? { find(e.shortcut, code: e.keyCode, e.modifierFlags) }

    static func find(_ key: Character?, code: UInt16, _ flags: NSEvent.ModifierFlags) -> ActionItem? {
        let mods = flags.intersection([.command, .shift, .control, .option])
        guard !mods.isDisjoint(with: [.command, .control]) else { return nil }
        // Where digits need ⇧ (French), the key that has the digit on it counts too, after everything else.
        let digit = USKeys.character[UInt32(code)].flatMap { $0.isNumber ? $0 : nil }
        let items = (NSApp.mainMenu?.items ?? []).flatMap { $0.submenu?.items ?? [] }.compactMap { $0 as? ActionItem }
        for k in [code == 48 ? "\t" : key, digit].compactMap({ $0 }) {
            for item in items {
                // "+" is ⇧= on many keyboards. Take it with and without ⇧.
                let plus = item.keyEquivalent == "+"
                guard item.keyEquivalent.first == k || plus && k == "=" else { continue }
                if item.keyEquivalentModifierMask == (plus ? mods.subtracting(.shift) : mods) { return item }
            }
        }
        return nil
    }
    func trigger() { run() }
}

@MainActor
final class WorkspaceRow: NSView, NSTextFieldDelegate {
    private let title = NSTextField(labelWithString: ""), status = NSTextField(labelWithString: ""), note = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private var hover = false { didSet { refresh() } }
    private var selected = false, armed = false, unread = false, drop = false
    private var label: Label?
    private var states: [(n: Int, name: String, color: NSColor)] = []
    /// The copy held in the hand. Gets a background so rows below do not show through.
    var lifted = false { didSet { if lifted { floatShadow() } } }
    /// Takes the place of the unread square and the close button.
    var hint: String?
    private var editing: ((String?) -> Void)?
    var onClose: (() -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        title.delegate = self
        note.font = .systemFont(ofSize: 10)
        [status, note].forEach { $0.maximumNumberOfLines = 1; $0.lineBreakMode = .byTruncatingTail }
        closeButton.isBordered = false
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 8
        closeButton.target = self
        closeButton.action = #selector(close)
        closeButton.refusesFirstResponder = true
        [title, status, note, closeButton].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
        closeButton.setAccessibilityLabel(L("Close Workspace"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    /// Always fit the row instead of adding the difference. If it changes again mid-animation, added values stay wrong.
    override func resize(withOldSuperviewSize old: NSSize) {
        guard let row = superview as? NSTableRowView else { return super.resize(withOldSuperviewSize: old) }
        frame = NSRect(x: frame.minX, y: 1, width: row.bounds.width - frame.minX * 2, height: row.bounds.height - 2)
    }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard !lifted, let v = super.hitTest(p) else { return nil }
        // Clicking the name is clicking the row. Only an edited field and the close button receive clicks themselves.
        return v === closeButton || editing != nil ? v : self
    }

    /// Counts per Claude state, without the empty ones.
    static func counts(_ ws: Workspace) -> [(n: Int, name: String, color: NSColor)] {
        let phases = ws.tabs.compactMap { $0.claude?.phase }
        return [
            (phases.filter { $0 == .running }.count, "Running", .running), (phases.filter { $0 == .ask }.count, "Ask", .ask),
            (phases.filter { $0 == .idle }.count, "Idle", .idle), (ws.subagents, "Sub", .sub), (ws.shells, "BG", .shell),
        ].filter { $0.0 > 0 }
    }

    /// What a row shows. Including idle would put text on every row and bury the working ones.
    static func news(_ ws: Workspace) -> [(n: Int, name: String, color: NSColor)] { counts(ws).filter { $0.name != "Idle" } }

    /// "■ 1 Running   ■ 1 Sub". Gets tighter when space is short, so everything still fits.
    private static func status(_ all: [(n: Int, name: String, color: NSColor)], tight: Bool, names: Bool = true) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for c in all {
            out.append(NSAttributedString(string: "■", attributes: [.foregroundColor: c.color, .font: NSFont.systemFont(ofSize: tight ? 5 : 7), .baselineOffset: 1, .kern: tight ? 1 : 2]))
            out.append(NSAttributedString(string: names ? "\(c.n) \(tight && c.name == "Running" ? "Run" : c.name)\(tight ? " " : "   ")" : "\(c.n)  ",
                                          attributes: [.foregroundColor: ["Running", "Ask"].contains(c.name) ? c.color : .inkMuted, .font: NSFont.systemFont(ofSize: 10)]))
        }
        return out
    }

    func show(_ ws: Workspace, selected: Bool, armed: Bool, drop: Bool) {
        // Unread tabs of the selected workspace are visible in the tab bar. Do not repeat it here (owner, 2026-12-16).
        (self.selected, self.armed, unread, self.drop, label) = (selected, armed, ws.unread && !selected, drop, ws.label)
        if editing == nil { title.stringValue = ws.name }
        toolTip = ([ws.name] + [Self.counts(ws).map { "\($0.n) \($0.name)" }.joined(separator: " · ")].filter { !$0.isEmpty }).joined(separator: "\n")
        setAccessibilityLabel(toolTip)
        states = Self.news(ws)
        note.stringValue = ws.noteLine
        note.textColor = .hex(ws.notes.min { $0.key < $1.key }?.value.color) ?? .inkMuted
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        title.textColor = selected || lifted || unread || states.contains { ["Running", "Ask"].contains($0.name) } ? .ink : .inkMuted
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = drop ? NSColor.accent.withAlphaComponent(0.3).cgColor
                : selected || lifted ? NSColor.chromeRaised.cgColor : hover ? NSColor.chromeRaised.withAlphaComponent(0.55).cgColor : nil
            layer?.borderColor = (drop ? NSColor.accent : .chromeLine).cgColor
            layer?.borderWidth = drop || selected || lifted ? 1 : 0
        }
        closeButton.isHidden = !(hover && hint == nil || armed) || editing != nil
        closeButton.layer?.backgroundColor = armed ? NSColor.danger.cgColor : nil
        closeButton.attributedTitle = NSAttributedString(string: armed ? L("Close") : "✕", attributes: [
            .foregroundColor: armed ? NSColor.chromeRaised : NSColor.inkMuted, .font: NSFont.systemFont(ofSize: 10, weight: .semibold)])
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let cw: CGFloat = armed ? 36 : 18
        closeButton.frame = NSRect(x: w - cw - 6, y: 7, width: cw, height: 17)
        let x: CGFloat = 14
        title.frame = NSRect(x: x, y: 7, width: w - x - 8 - (!closeButton.isHidden ? cw + 2 : hint.map { Hints.width($0) + 4 } ?? (unread ? 12 : 0)), height: 17)
        status.frame = NSRect(x: x, y: 25, width: w - x - 2, height: 14)
        let ways = [Self.status(states, tight: false), Self.status(states, tight: true), Self.status(states, tight: true, names: false)]
        status.attributedStringValue = ways.first { $0.size().width + 2 <= status.frame.width } ?? ways[2]
        note.frame = NSRect(x: x, y: states.isEmpty ? 25 : 40, width: w - x - 8, height: 14)
        note.isHidden = note.stringValue.isEmpty
    }

    override func draw(_ dirty: NSRect) {
        if let label {
            label.color.setFill()
            NSBezierPath(roundedRect: NSRect(x: 4, y: 7, width: 4, height: bounds.height - 14), xRadius: 2, yRadius: 2).fill()
        }
        guard closeButton.isHidden else { return }
        if let hint { return Hints.draw(hint, right: bounds.width - 8, midY: 15.5) }
        guard unread else { return }
        NSColor.accent.setFill()
        NSRect(x: bounds.width - 16, y: 12, width: 6, height: 6).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    @objc private func close() { onClose?() }
    func isCloseButton(_ v: NSView) -> Bool { v === closeButton }

    // MARK: Renaming

    func edit(_ name: String, done: @escaping (String?) -> Void) {
        guard editing == nil else { return }
        editing = done
        title.stringValue = name
        title.isEditable = true
        title.isSelectable = true
        refresh()
        window?.makeFirstResponder(title)
        title.currentEditor()?.selectAll(nil)
    }

    private func finish(_ name: String?) {
        guard let done = editing else { return }
        editing = nil
        title.isEditable = false
        title.isSelectable = false
        done(name)
    }

    func controlTextDidEndEditing(_ n: Notification) { finish(title.stringValue) }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(cancelOperation(_:)) else { return false }
        finish(nil)
        return true
    }
}

/// The character above the usage. Shows the combined state of all workspaces as a face and a few words. Its feet touch the line above the usage.
@MainActor
final class PipDen: NSView {
    static let height: CGFloat = 40
    private let face = Face()
    /// Middle of the character's feet.
    static let foot: CGFloat = 29
    private var ask = 0, running = 0, total = 0
    private var chara = Chara.pip
    private var gesture: Chara.Gesture?
    private var next: Timer?

    init() {
        super.init(frame: .zero)
        addSubview(face)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    func wear(_ c: Chara) { chara = c; refresh() }
    var charaID: String { chara.id }
    /// Empty space above the character's head.
    var headroom: CGFloat {
        let c = total == 0 ? .pip : chara
        return Self.height - c.foot.y * c.dot(window?.backingScaleFactor ?? 2)
    }

    /// Where the text can end while a visitor is here, if the character is free for one. Work may start or stop during the visit, so it counts the longest text.
    var freeFrom: CGFloat? {
        guard total > 0, ask == 0 else { return nil }
        return 53 + ["all idle", "\(max(total, 88)) running"].map { NSAttributedString(string: $0, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).size().width }.max()!
    }

    /// Waves at a visitor, startled first if it is the same character. nil: the visitor left.
    func greet(twin: Bool?) {
        next?.invalidate()
        guard let twin, freeFrom != nil else { return rest() }
        gesture = twin ? .startle : .wave
        refresh()
        func after(_ s: Double, _ run: @escaping @MainActor (PipDen) -> Void) {
            next = .scheduledTimer(withTimeInterval: s, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self.map(run) } }
        }
        // The visitor may never say goodbye.
        guard twin else { return after(6) { $0.rest() } }
        after(0.8) {
            $0.gesture = .wave
            $0.refresh()
            after(5.2) { $0.rest() }
        }
    }

    private func rest() {
        next?.invalidate()
        guard gesture != nil else { return }
        gesture = nil
        refresh()
    }

    func show(_ phases: [ClaudeState.Phase]) {
        (ask, running, total) = (phases.filter { $0 == .ask }.count, phases.filter { $0 == .running }.count, phases.count)
        if freeFrom == nil { rest() }
        refresh()
    }

    private func refresh() {
        // What needs attention first: asking, then working, then idle.
        face.show(total == 0 ? nil : gesture.flatMap { chara.gestures[$0] } ?? chara.art[ask > 0 ? .ask : running > 0 ? .running : .idle])
        needsLayout = true
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsLayout = true }

    override func layout() {
        super.layout()
        // Whoever stands here, the middle of the feet is in the same place. The prompt uses Pip's box.
        let c = total == 0 ? .pip : chara, scale = window?.backingScaleFactor ?? 2, dot = c.dot(scale)
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        face.frame = NSRect(x: snap(Self.foot - c.foot.x * dot), y: snap(bounds.height - c.foot.y * dot), width: c.frame.width * dot, height: c.frame.height * dot)
    }

    private var lines: [NSAttributedString] {
        func line(_ s: String, _ f: NSFont, _ c: NSColor) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c]) }
        let bold = NSFont.systemFont(ofSize: 13, weight: .semibold)
        var lines = [ask > 0 ? line("\(ask) ask", bold, .ask) : running > 0 ? line("\(running) running", bold, .running) : line("all idle", .systemFont(ofSize: 13, weight: .medium), .inkMuted)]
        if ask > 0, running > 0 { lines.append(line("\(running) running", .systemFont(ofSize: 10), .inkMuted)) }
        return lines
    }

    override func draw(_ r: NSRect) {
        guard total > 0 else { return }
        let lines = lines
        // Centre the text block on Pip's centre.
        var y = ((bounds.height - 15) - lines.map { $0.size().height }.reduce(0, +) / 2).rounded()
        for l in lines {
            l.draw(at: NSPoint(x: 53, y: y))
            y += l.size().height
        }
    }
}

/// What the character says when a new version is ready. Click to install it.
@MainActor
final class UpdateBubble: NSButton {
    static let height: CGFloat = 25
    /// Size of the steps at the corners and the tail, the same as Pip's dots.
    private static let dot: CGFloat = 2, tail: CGFloat = 6
    private static let font = NSFont.systemFont(ofSize: 9, weight: .semibold)
    var onPress: (() -> Void)?
    var version: String? {
        didSet {
            isHidden = version == nil
            toolTip = version.map { L("Install pipden \($0)") }
        }
    }
    private var hover = false { didSet { needsDisplay = true } }

    init() {
        super.init(frame: .zero)
        (title, isBordered, isHidden, refusesFirstResponder) = (L("Update available"), false, true, true)
        (target, action) = (self, #selector(press))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: ceil(text.size().width) + 16, height: NSView.noIntrinsicMetric) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    @objc private func press() { onPress?() }

    private var text: NSAttributedString { NSAttributedString(string: title, attributes: [.font: Self.font, .foregroundColor: NSColor.ink]) }

    /// The box with stepped corners and a tail that points at the character's head, made smaller by `inset`.
    private func shape(_ inset: CGFloat) -> [NSRect] {
        let d = Self.dot, box = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - Self.tail).insetBy(dx: inset, dy: inset)
        let x = PipDen.foot - frame.minX
        // The tail gets one step narrower per row. Inside, it starts higher to open the box's lower edge.
        let steps = (0..<3).map { i in NSRect(x: x - CGFloat(3 - i) * d + inset, y: bounds.height - Self.tail + CGFloat(i) * d - inset, width: CGFloat(3 - i) * 2 * d - 2 * inset, height: d) }
        return [box.insetBy(dx: d, dy: 0), box.insetBy(dx: 0, dy: d)] + steps.filter { $0.width > 0 }
    }

    override func draw(_ dirty: NSRect) {
        (hover || isHighlighted ? NSColor.product : .inkMuted).setFill()
        shape(0).forEach { $0.fill() }
        (isHighlighted ? NSColor.chromeLine : .chromeRaised).setFill()
        shape(1).forEach { $0.fill() }
        let s = text.size()
        text.draw(at: NSPoint(x: 8, y: ((bounds.height - Self.tail - s.height) / 2).rounded()))
    }
}

/// 5h and 7d usage at the very bottom, a block for each tool.
@MainActor
final class UsageView: NSView, NSViewToolTipOwner {
    var usages: [Usage] = [] { didSet { (needsDisplay, needsLayout) = (true, true) } }
    static let block: CGFloat = 50
    var account: StatusLine.Account? { didSet { (needsDisplay, needsLayout) = (true, true) } }
    private var timer: Timer?

    init() {
        super.init(frame: .zero)
        // Count the remaining time again.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] t in
            MainActor.assumeIsolated { if let self { self.needsDisplay = true } else { t.invalidate() } }
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    /// The account's mail, on the first line only.
    override func layout() {
        super.layout()
        removeAllToolTips()
        if account != nil, let i = usages.firstIndex(where: { $0.name == "claude" }) {
            addToolTip(NSRect(x: 0, y: 1 + CGFloat(i) * Self.block, width: bounds.width, height: 19), owner: self, userData: nil)
        }
    }
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        [account?.org, account?.email].compactMap { $0 }.joined(separator: "\n")
    }

    static func remaining(_ reset: Double, now: Double = Date().timeIntervalSince1970) -> String {
        guard reset > 0 else { return "" }
        let s = Int(min(max(0, reset - now), 1e9)), d = s / 86400, h = s % 86400 / 3600, m = s % 3600 / 60
        return d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    override func draw(_ dirty: NSRect) {
        for (i, u) in usages.enumerated() { draw(u, top: CGFloat(i) * Self.block) }
    }

    private func draw(_ u: Usage, top: CGFloat) {
        NSColor.chromeLine.setFill()
        NSRect(x: 10, y: top, width: bounds.width - 20, height: 1).fill()
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ c: NSColor) {
            (s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: c])
        }
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        ([u.name, u.name == "claude" ? account?.org : u.plan].compactMap { $0 }.joined(separator: " · ") as NSString)
            .draw(in: NSRect(x: 12, y: top + 6, width: bounds.width - 24, height: 13), withAttributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.inkMuted, .paragraphStyle: p])
        let now = Date().timeIntervalSince1970
        for (i, w) in u.windows.prefix(2).enumerated() {
            let (label, raw, reset) = (w.label, w.percent, w.reset)
            let y = top + CGFloat(21 + i * 16)
            // Once the reset time has passed it is 0, even before a new value arrives.
            let pct = raw.map { reset > 0 && now >= reset ? 0 : $0 }
            text(label, 12, y, .inkMuted)
            // Sixteen squares (eight when narrow). Any use at all fills one.
            let cells = bounds.width < 184 ? 8 : 16, after = CGFloat(34 + cells * 4)
            let full = pct.map { Int((Double(min(100, $0) * cells) / 100).rounded(.up)) } ?? 0
            for k in 0..<cells {
                (k < full ? NSColor.level(pct ?? 0) : .chromeLine).setFill()
                NSRect(x: 34 + CGFloat(k) * 4, y: y + 4, width: 3, height: 6).fill()
            }
            text(pct.map { "\($0)%" } ?? "–", after + 8, y, .ink)
            text(Self.remaining(reset, now: now), after + (cells == 8 ? 37 : 42), y, .inkMuted)
        }
    }
}

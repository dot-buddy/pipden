import AppKit

/// One window: sidebar on the left, tab bar on top, terminal in the rest.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    private static let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers").path
    let window: NSWindow
    let store: Store
    let sidebar: Sidebar
    let tabs: TabBar
    private let root = RootView()
    /// Between two tabs side by side. Drag it to share the width differently.
    private let splitLine = SplitLine()
    /// Where a tab dragged over the terminal would go.
    private let dropZone = NSView()
    private var dropSide: Store.Side?
    /// The tab in the hand while it is over the terminal.
    private weak var carried: Tab?
    private unowned let app: Windows
    private var state: AppState { app.state }
    private(set) var background: NSColor?

    init(store: Store, app: Windows) {
        self.store = store
        self.app = app
        sidebar = Sidebar(store: store)
        tabs = TabBar(store: store)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "pipden"
        window.minSize = NSSize(width: 480, height: 280)
        window.tabbingMode = .disallowed
        // The tabs are inside the system title bar, which would drag the window along with a tab. `titlebarPress` drags it instead.
        window.isMovable = false
        window.delegate = self
        root.store = store
        root.sidebar = sidebar
        root.tabs = tabs
        [root.stage, tabs, sidebar, root.divider].forEach(root.addSubview)
        [splitLine, dropZone].forEach(root.stage.addSubview)
        dropZone.wantsLayer = true
        dropZone.layer?.cornerRadius = 8
        dropZone.isHidden = true
        splitLine.isHidden = true
        root.stage.onLayout = { [weak self] in self?.arrange() }
        splitLine.onDrag = { [weak self] x in self?.dragSplit(x) }
        window.contentView = root
        Self.alive += 1
        place()

        sidebar.onFocusTerminal = { [weak self] in self?.focusTerminal() }
        sidebar.mustAsk = { [weak self] in self?.mustAsk($0.tabs) == true }
        sidebar.onClose = { [weak self] in self?.askClose($0) }
        sidebar.chara = { [weak self] in self?.state.chara }
        tabs.sidebar = sidebar
        store.onTabMoved = { [weak self] in self?.app.applyUsage() }
        tabs.onClose = { [weak self] in self?.askClose($0) }
        tabs.onRename = { [weak self] in self?.rename($0) }
        tabs.onStage = { [weak self] t, e in self?.hover(t, e) ?? false }
        tabs.onStageDrop = { [weak self] t in self?.dropOnStage(t) ?? false }
        store.onChange = { [weak self] in self?.render() }
        store.onSelect = { [weak self] in self?.showSelected() }
        store.onTabRemoved = { [weak self] tab in self?.remove(tab) }
        // Showing only a fresh empty workspace looks like ⌘W did nothing. Close the window too (same as cmux).
        store.onLastClosed = { NSApp.hide(nil) }
    }

    /// Opens where it was saved. The first time, where an older version left it; a new window opens slightly off the current one.
    private func place() {
        if let f = store.frame {
            window.setFrame(from: f)
            return screensChanged()
        }
        if let from = app.all.last(where: { $0.store === app.state.current })?.store.frame.map({ ($0 as NSString).components(separatedBy: " ").compactMap(Double.init) }), from.count >= 4 {
            var r = NSRect(x: from[0] + 28, y: from[1] - 28, width: from[2], height: from[3])
            if let s = (NSScreen.screens.first { $0.frame.contains(NSPoint(x: from[0] + 40, y: from[1] + from[3] - 40)) } ?? .main)?.visibleFrame {
                r.origin.x = max(s.minX, min(r.minX, s.maxX - r.width))
                r.origin.y = max(s.minY, min(r.minY, s.maxY - r.height))
            }
            window.setFrame(r, display: false)
        } else if Env.test("PIPDEN_HOME") != nil || !window.setFrameUsingName("main") {
            window.center()
        }
    }

    private func keepFrame() {
        guard !window.styleMask.contains(.fullScreen) else { return }
        store.frame = window.frameDescriptor
        frames[app.screens().map(\.frame)] = window.frame
    }

    /// Where the window was for each set of screens. macOS leaves a window that is not movable where it is, even when its screen is unplugged.
    private var frames: [[NSRect]: NSRect] = [:]
    func screensChanged() {
        let screens = app.screens()
        guard !window.styleMask.contains(.fullScreen), let first = screens.first?.visible else { return }
        var r = frames[screens.map(\.frame)] ?? window.frame
        // Enough of the top has to show to grab it.
        let top = NSRect(x: r.minX, y: r.maxY - RootView.barHeight, width: r.width, height: RootView.barHeight)
        if !screens.contains(where: { let i = $0.visible.intersection(top); return i.width >= 120 && i.height >= 20 }) {
            r.size = NSSize(width: min(r.width, first.width), height: min(r.height, first.height))
            r.origin = NSPoint(x: max(first.minX, min(r.minX, first.maxX - r.width)), y: max(first.minY, min(r.minY, first.maxY - r.height)))
        }
        if r != window.frame { window.setFrame(r, display: true) }
        frames[screens.map(\.frame)] = window.frame
    }

    /// Fills the window. The app starts the remaining tabs one by one.
    func start(like other: MainWindow?) {
        keepFrame()
        sidebar.dress()
        sidebar.onUpdate = { [weak self] in self?.app.onUpdate?() }
        sidebar.show(update: app.update)
        if let c = other?.background ?? (window.effectiveAppearance.isDark ? nil : GhosttyApp.shared.background) { paint(c) }
        showSelected()
        store.changed()
    }

    // MARK: Terminals

    /// For testing: number of live window objects.
    nonisolated(unsafe) static var alive = 0
    deinit { Self.alive -= 1 }

    /// Creates the terminal of a tab, hidden or not: Claude has to run in the background too.
    func makePane(_ tab: Tab) {
        guard tab.pane == nil, let ws = store.workspace(of: tab) else { return }
        let view = TerminalView(directory: tab.cwd, environment: [
            "PIPDEN_WORKSPACE_ID": ws.id.uuidString, "PIPDEN_TAB_ID": tab.id.uuidString, "PIPDEN_SOCKET": Files.socket.path,
            // Tells our status line script to print its one line for this app and where to write `StatusLine`.
            "PIPDEN_STATUS_V1": Files.status.path,
            // `pipden` inside tabs is the command in Helpers/. The same name in MacOS/ is the app itself, which the engine
            // would add to PATH; a PATH given here replaces the engine's, so MacOS/ stays out.
            "GHOSTTY_BIN_DIR": Self.helpers,
            "PATH": (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin") + ":" + Self.helpers,
        ], startInput: tab.startInput)
        tab.startInput = nil
        let pane = TerminalPane(terminal: view)
        tab.pane = pane
        view.onTitle = { [weak self, weak tab] t in
            guard let self, let tab, tab.title != t else { return }
            // While working, Claude changes the mark in front of its title every second. If the visible name is the same, neither redraw nor save.
            let before = tab.name
            tab.title = t
            if tab.name != before { store.changed() }
        }
        view.onPwd = { [weak self, weak tab] p in
            guard let self, let tab, tab.cwd != p else { return }
            tab.cwd = p
            store.changed()
        }
        view.onBackground = { [weak self] c in self?.paint(c) }
        view.onTTY = { [weak self] in self?.app.syncStatus() }
        view.onProgram = { [weak self, weak tab] in if let tab { self?.app.programChanged(tab) } }
        view.onFocus = { [weak self, weak tab] in if let tab { self?.store.focus(tab) } }
        view.onClose = { [weak self, weak tab] in if let tab { self?.store.close(tab) } }
        view.onAskClose = { [weak self, weak tab] in if let tab { self?.askClose(tab) } }
        view.onNotify = { [weak self, weak tab] title, body in
            // We already know about Claude from its status file. Do not notify twice.
            guard let self, let tab, tab.claude == nil else { return }
            app.notify(tab, title: title.isEmpty ? tab.name : title, body: body)
        }
        pane.isHidden = tab !== store.selected?.selectedTab
        pane.frame = root.stage.bounds
        root.stage.addSubview(pane, positioned: .below, relativeTo: splitLine)
        arrange()
        // The engine layer is white until the first frame. Put the background colour under it so new tabs do not flash.
        view.layer?.backgroundColor = (background ?? window.backgroundColor).cgColor
    }

    private func remove(_ tab: Tab) {
        app.forget(tab)
        if let pid = tab.claude?.pid { ClaudeResume.closing.insert(pid) }
        guard let pane = tab.pane else { return }
        pane.terminal.close()
        pane.removeFromSuperview()
        tab.pane = nil
    }

    private func showSelected() {
        guard store.selected?.selectedTab != nil else { return }
        showPanes()
        focusTerminal()
        markSeen()
    }

    /// The selected tab, and the one beside it if it has one.
    private func showPanes() {
        guard let ws = store.selected, let tab = ws.selectedTab else { return }
        makePane(tab)
        let other = ws.partner(of: tab)
        if let other { makePane(other) }
        for t in store.allTabs { t.pane?.isHidden = t !== tab && t !== other }
        arrange()
    }

    /// Sizes every terminal, hidden ones too: a program in the background already has the size it will be shown at.
    private func arrange() {
        let b = root.stage.bounds
        // Not laid out yet.
        guard b.width > 2 else { return }
        var line: CGFloat?
        for ws in store.workspaces {
            for t in ws.tabs {
                guard let pane = t.pane else { continue }
                guard let p = ws.pair(of: t) else {
                    if pane.frame != b { pane.frame = b }
                    continue
                }
                let x = (b.width * p.ratio).rounded()
                let f = p.left == t.id ? NSRect(x: 0, y: 0, width: x - 1, height: b.height) : NSRect(x: x + 1, y: 0, width: b.width - x - 1, height: b.height)
                if pane.frame != f { pane.frame = f }
                if ws === store.selected, let s = ws.selectedTab, ws.pair(of: s) == p { line = x }
            }
        }
        splitLine.isHidden = line == nil
        if let line { splitLine.frame = NSRect(x: line - 3, y: 0, width: 6, height: b.height) }
    }

    private func dragSplit(_ x: CGFloat) {
        guard let ws = store.selected, let t = ws.selectedTab, let r = splitRatio(x) else { return }
        store.setRatio(ws, of: t, Double(r))
        arrange()
    }

    private func splitRatio(_ x: CGFloat) -> CGFloat? {
        let w = root.stage.bounds.width
        guard w > 0 else { return nil }
        return min(max(root.stage.convert(NSPoint(x: x, y: 0), from: nil).x / w, 0.15), 0.85)
    }

    // MARK: Dragging a tab over the terminal

    /// Over the terminal: shows the half where the tab would go, beside the tab that was on screen before it was picked up.
    private func hover(_ t: Tab, _ e: NSEvent) -> Bool {
        let b = root.stage.bounds, p = root.stage.convert(e.locationInWindow, from: nil)
        guard b.contains(p), let shown = tabs.pressedFrom, shown !== t, let ws = store.workspace(of: shown), ws === store.workspace(of: t) else {
            leaveStage(t)
            return false
        }
        // Show the tab it goes beside, not the one in the hand.
        if store.selected !== ws || ws.selectedTab !== shown { store.select(shown) }
        let side: Store.Side = p.x < b.midX ? .left : .right
        dropSide = side
        carried = t
        dropZone.layer?.backgroundColor = NSColor.accent.withAlphaComponent(0.16).cgColor
        dropZone.frame = NSRect(x: side == .left ? 6 : b.width / 2 + 2, y: 6, width: b.width / 2 - 8, height: b.height - 12)
        dropZone.isHidden = false
        return true
    }

    private func leaveStage(_ t: Tab) {
        guard dropSide != nil else { return }
        (dropSide, carried) = (nil, nil)
        dropZone.isHidden = true
        store.select(t)
    }

    /// nil: the drag stopped without a drop.
    private func dropOnStage(_ t: Tab?) -> Bool {
        let side = dropSide, hand = carried
        (dropSide, carried) = (nil, nil)
        dropZone.isHidden = true
        guard let t, let side, let shown = tabs.pressedFrom else {
            // The drag stopped over the terminal: show the tab that was in the hand again, as a plain press would.
            if side != nil, let hand, store.workspace(of: hand) != nil { store.select(hand) }
            return false
        }
        store.pair(t, beside: shown, on: side)
        return true
    }

    func focusTerminal() {
        guard let pane = store.selected?.selectedTab?.pane else { return }
        window.makeFirstResponder(pane.terminal)
    }

    private func render() {
        sidebar.reload()
        tabs.reload()
        showPanes()
        root.needsLayout = true
        window.title = store.selected.map { $0.name } ?? "pipden"
        showStatus()
        app.badge()
        // Tabs created in the background (by a command) start right away too.
        for t in store.allTabs where t.pane == nil && !app.isWaiting(t) { makePane(t) }
    }

    /// The account of the selected tab's Claude, under the usage.
    func showStatus() {
        if let s = store.selected?.selectedTab?.claude.flatMap(StatusLine.read) { app.account = s.account }
        sidebar.show(app.account)
    }

    /// Paints the window and the selected tab in the terminal's background colour.
    private func paint(_ c: NSColor) {
        background = c
        window.backgroundColor = c
        tabs.paper = c
        store.allTabs.forEach { $0.view?.layer?.backgroundColor = c.cgColor }
        root.stage.layer?.backgroundColor = c.cgColor
    }

    // MARK: Closing and renaming

    func askClose(_ tab: Tab) {
        // The only tab takes its workspace with it.
        confirmClose([tab], L("Close this tab?"), tab.name) { [weak self] in self?.store.close(tab) }
    }

    func askClose(_ ws: Workspace) {
        confirmClose(ws.tabs, L("Close this workspace?"), ws.tabs.count > 1 ? L("\(ws.name) · Tabs: \(ws.tabs.count)") : ws.name) { [weak self] in self?.store.close(ws) }
    }

    /// Whether to ask before closing. If something is working we ask even with "ask before closing" off.
    private func mustAsk(_ tabs: [Tab]) -> Bool { state.confirmClose || tabs.contains(where: \.isBusy) }

    private func confirmClose(_ tabs: [Tab], _ title: String, _ name: String, whole: Bool = false, run: @escaping () -> Void) {
        guard window.attachedSheet == nil else { return }
        guard mustAsk(tabs) else { return run() }
        let a = NSAlert()
        a.messageText = title
        let last = state.stores.count > 1 && tabs.count == store.allTabs.count
        a.informativeText = ([name, ""] + (last && !whole ? [L("This is the last workspace here, so the window closes too.")] : []) + closeNote(tabs)).joined(separator: "\n")
        a.addButton(withTitle: L("Close"))
        a.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        a.window.preventsApplicationTerminationWhenModal = false
        a.showsSuppressionButton = state.confirmClose
        a.suppressionButton?.title = L("Don't ask again unless something is working")
        a.beginSheetModal(for: window) { [weak self] r in
            guard r == .alertFirstButtonReturn else { self?.focusTerminal(); return }
            if a.suppressionButton?.state == .on { self?.state.confirmClose = false }
            run()
        }
    }

    /// What closing interrupts and what can come back.
    private func closeNote(_ tabs: [Tab]) -> [String] {
        let claudes = tabs.compactMap(\.claude), pids = Set(claudes.map(\.pid))
        let running = claudes.filter { $0.phase == .running }.count, asking = claudes.filter { $0.phase == .ask }.count
        let shells = ClaudeWatch.liveFiles("bg").filter { pids.contains($0.pid) }.count
        let others = tabs.flatMap(\.programs)
        var lines: [String] = []
        let who = Self.agents(claudes)
        if running > 0 { lines.append(L("\(who) sessions working: \(running). Their current replies will be cut off.")) }
        if asking > 0 { lines.append(L("\(who) sessions waiting for your answer: \(asking).")) }
        if shells > 0 { lines.append(L("Background commands that will stop: \(shells).")) }
        if !others.isEmpty { lines.append(L("These programs will stop: \(others.joined(separator: ", "))")) }
        lines.append(claudes.isEmpty ? L("You can reopen it with ⌘⇧T.") : L("Reopen it with ⌘⇧T and the \(who) conversation continues."))
        return lines
    }

    /// "Claude", "Codex" or "Claude and Codex", for what runs in these tabs.
    static func agents(_ states: [ClaudeState]) -> String {
        let kinds = Set(states.map(\.agent))
        return kinds.count > 1 ? L("Claude and Codex") : kinds.first == .codex ? "Codex" : "Claude"
    }

    func rename(_ tab: Tab) {
        let a = NSAlert()
        a.messageText = L("Tab Name")
        a.informativeText = L("Leave it empty to use the automatic name.")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        let before = tab.name
        f.stringValue = before
        a.accessoryView = f
        a.addButton(withTitle: L("Rename"))
        a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = f
        a.window.preventsApplicationTerminationWhenModal = false
        a.beginSheetModal(for: window) { [weak self] r in
            // If nothing was changed, keep the automatic name.
            if r == .alertFirstButtonReturn, f.stringValue != before { self?.store.rename(tab, f.stringValue) }
            self?.focusTerminal()
        }
    }

    /// The tab you are looking at counts as read.
    func markSeen() {
        guard NSApp.isActive, app.current === self, let ws = store.selected, let tab = ws.selectedTab else { return }
        // The tab beside it is on screen too.
        for t in [tab, ws.partner(of: tab)].compactMap({ $0 }) where t.unread {
            store.setUnread(t, false)
            app.notifier.clear(t.id)
        }
    }

    func windowDidBecomeKey(_ n: Notification) {
        state.currentID = store.id
        markSeen()
        // The character may have been changed in Dot Buddy.
        sidebar.dress()
    }
    func windowDidMove(_ n: Notification) { keepFrame() }
    func windowDidResize(_ n: Notification) { keepFrame() }
    func windowDidEnterFullScreen(_ n: Notification) { fullChanged() }
    func windowDidExitFullScreen(_ n: Notification) { fullChanged() }
    private func fullChanged() { root.needsLayout = true }
    /// For testing: lays out as in full screen without taking over the screen.
    func fakeFull(_ on: Bool) {
        root.fakeFull = on
        fullChanged()
    }

    /// Red button: with one window it only hides (Claude keeps running, and clicking the dock brings it back). With more, it closes this window.
    func windowShouldClose(_ w: NSWindow) -> Bool {
        if state.stores.count == 1 { NSApp.hide(nil) } else { askCloseWindow() }
        return false
    }

    private func askCloseWindow() {
        confirmClose(store.allTabs, L("Close this window?"), L("Workspaces: \(store.workspaces.count) · Tabs: \(store.allTabs.count)"), whole: true) { [weak self] in
            if let self { state.close(store) }
        }
    }
}

/// Layout. Drag the divider to change the sidebar width.
@MainActor
final class RootView: NSView {
    weak var store: Store?
    var sidebar: Sidebar!, tabs: TabBar!
    let stage = Stage()
    let divider = Divider()
    static let barHeight: CGFloat = 36
    var fakeFull = false
    var isFull: Bool { fakeFull || window?.styleMask.contains(.fullScreen) == true }

    init() {
        super.init(frame: .zero)
        stage.wantsLayer = true
        divider.onDrag = { [weak self] x in
            guard let self, let store else { return }
            store.sidebarWidth = Double(min(max(150, x), min(420, bounds.width - 300)))
            needsLayout = true
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard let store else { return }
        let w = store.sidebarHidden ? 0 : CGFloat(store.sidebarWidth)
        sidebar.isHidden = store.sidebarHidden
        divider.isHidden = store.sidebarHidden
        sidebar.frame = NSRect(x: 0, y: 0, width: w, height: bounds.height)
        divider.frame = NSRect(x: w - 3, y: 0, width: 6, height: bounds.height)
        // With the sidebar hidden, the traffic lights are left of the tabs.
        tabs.lead = store.sidebarHidden && !isFull ? 80 : 8
        tabs.frame = NSRect(x: w, y: 0, width: bounds.width - w, height: Self.barHeight)
        stage.frame = NSRect(x: w, y: Self.barHeight, width: bounds.width - w, height: max(0, bounds.height - Self.barHeight))
    }
}

/// Holds the terminals. They are placed by hand: one fills it, or two share it.
@MainActor
final class Stage: NSView {
    var onLayout: (() -> Void)?
    override func resizeSubviews(withOldSize s: NSSize) { onLayout?() }
    override func layout() {
        super.layout()
        onLayout?()
    }
}

/// The line between two terminals side by side.
@MainActor
final class SplitLine: NSView {
    var onDrag: ((CGFloat) -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with e: NSEvent) {}
    override func mouseDragged(with e: NSEvent) { onDrag?(e.locationInWindow.x) }
    override func draw(_ r: NSRect) {
        NSColor.chromeLine.setFill()
        NSRect(x: floor(bounds.midX) - 0.5, y: 0, width: 1, height: bounds.height).fill()
    }
}

@MainActor
final class Divider: NSView {
    var onDrag: ((CGFloat) -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with e: NSEvent) {}
    override func mouseDragged(with e: NSEvent) { onDrag?(e.locationInWindow.x) }
}

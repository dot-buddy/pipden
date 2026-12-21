import AppKit

/// Source of truth for the workspaces and tabs of one window. A change calls onChange once (changes in the same turn are merged) and is saved.
@MainActor
final class Store {
    let id: UUID
    private unowned let app: AppState
    private(set) var workspaces: [Workspace] = []
    private(set) var selectedID: UUID?
    var sidebarWidth: Double = 220 { didSet { if sidebarWidth != oldValue { app.saveSoon() } } }
    var sidebarHidden = false { didSet { changed() } }
    /// Window position and size (`frameDescriptor`).
    var frame: String? { didSet { if frame != oldValue { app.saveSoon() } } }

    var onChange: (() -> Void)?
    /// Just before a tab disappears. Cleans up its terminal.
    var onTabRemoved: ((Tab) -> Void)?
    /// The selected tab changed or was selected again. Show its terminal and focus it.
    var onSelect: (() -> Void)?
    /// The last workspace was closed. A new one is already there; now the window should go away.
    var onLastClosed: (() -> Void)?

    /// A tab moved to another workspace. Recount the per-workspace numbers.
    var onTabMoved: (() -> Void)?

    private var pendingChange = false

    init(app: AppState) {
        self.app = app
        id = UUID()
    }

    init(app: AppState, saved s: SavedWindow) {
        self.app = app
        id = s.id
        if let w = s.sidebarWidth { sidebarWidth = w }
        sidebarHidden = s.sidebarHidden ?? false
        frame = s.frame
        for w in s.workspaces where !w.tabs.isEmpty { workspaces.append(restore(w)) }
        selectedID = workspaces.first { $0.id == s.selectedID }?.id ?? workspaces.first?.id
    }

    var selected: Workspace? { workspaces.first { $0.id == selectedID } ?? workspaces.first }
    var allTabs: [Tab] { workspaces.flatMap(\.tabs) }

    func workspace(of tab: Tab) -> Workspace? { workspaces.first { $0.tabs.contains { $0 === tab } } }
    func workspace(_ id: UUID) -> Workspace? { workspaces.first { $0.id == id } }
    func tab(_ id: UUID) -> Tab? { allTabs.first { $0.id == id } }

    func changed() {
        app.saveSoon()
        guard !pendingChange else { return }
        pendingChange = true
        DispatchQueue.main.async { [self] in
            pendingChange = false
            onChange?()
        }
    }

    // MARK: Creating

    @discardableResult
    func newWorkspace(cwd: String? = nil, name: String? = nil, input: String? = nil, select: Bool = true) -> Workspace {
        let ws = Workspace(ref: app.newRef(), customName: name)
        ws.tabs = [Tab(cwd: cwd ?? Files.home, startInput: input)]
        ws.selectedTabID = ws.tabs[0].id
        // Right below the selected workspace (owner, 2026-12-15; it used to be at the bottom).
        let at = workspaces.firstIndex { $0.id == selectedID }.map { $0 + 1 } ?? workspaces.count
        workspaces.insert(ws, at: at)
        if select || workspaces.count == 1 { self.select(ws) } else { changed() }
        return ws
    }

    @discardableResult
    func newTab(in ws: Workspace, cwd: String? = nil, name: String? = nil, input: String? = nil, select: Bool = true) -> Tab {
        let tab = Tab(cwd: cwd ?? ws.selectedTab?.cwd ?? Files.home, customName: name, startInput: input)
        let at = ws.tabs.firstIndex { $0.id == ws.selectedTabID }.map { ws.insertionIndex($0 + 1) } ?? ws.tabs.count
        ws.tabs.insert(tab, at: at)
        if select { self.select(tab) } else { changed() }
        return tab
    }

    // MARK: Selecting

    func select(_ ws: Workspace) {
        selectedID = ws.id
        if ws.selectedTabID == nil { ws.selectedTabID = ws.tabs.first?.id }
        onSelect?()
        changed()
    }

    func select(_ tab: Tab) {
        guard let ws = workspace(of: tab) else { return }
        ws.selectedTabID = tab.id
        select(ws)
    }

    func selectWorkspace(number n: Int) {
        if let ws = workspaces[safe: n - 1] { select(ws) }
    }

    func selectTab(number n: Int) {
        guard let ws = selected, let tab = ws.tabs[safe: n - 1] else { return }
        select(tab)
    }

    func stepTab(_ d: Int) {
        guard let ws = selected, let i = ws.tabs.firstIndex(where: { $0 === ws.selectedTab }) else { return }
        select(ws.tabs[(i + d + ws.tabs.count) % ws.tabs.count])
    }

    func stepWorkspace(_ d: Int) {
        guard let ws = selected, let i = workspaces.firstIndex(where: { $0 === ws }) else { return }
        select(workspaces[(i + d + workspaces.count) % workspaces.count])
    }

    // MARK: Editing

    func rename(_ ws: Workspace, _ name: String?) { ws.customName = name.trimmedOrNil; changed() }
    func rename(_ tab: Tab, _ name: String?) { tab.customName = name.trimmedOrNil; changed() }

    func move(_ ws: Workspace, to index: Int) {
        guard let from = workspaces.firstIndex(where: { $0 === ws }) else { return }
        workspaces.remove(at: from)
        workspaces.insert(ws, at: min(max(0, index), workspaces.count))
        changed()
    }

    /// Returns where it went: it hops over two tabs side by side instead of coming between them.
    @discardableResult
    func move(_ tab: Tab, in ws: Workspace, to index: Int) -> Int {
        guard let from = ws.tabs.firstIndex(where: { $0 === tab }) else { return -1 }
        ws.tabs.remove(at: from)
        var to = min(max(0, index), ws.tabs.count)
        // Between the two of a pair it stays on the side it came from, until it reaches the far one.
        if to > 0, to < ws.tabs.count, let p = ws.pair(of: ws.tabs[to]), p.left == ws.tabs[to - 1].id, p.left != tab.id, p.right != tab.id {
            to += index > from ? -1 : 1
        }
        ws.tabs.insert(tab, at: to)
        guard to != from else { return from }
        // Dragged away from its partner, a tab stands alone again. Dragged over it, the two change sides.
        ws.tidyPairs()
        changed()
        return to
    }

    /// Moves a tab to the end of another workspace. If it was the one on screen, the view follows. A workspace left empty disappears.
    func move(_ tab: Tab, to target: Workspace) {
        guard let ws = workspace(of: tab), ws !== target, workspaces.contains(where: { $0 === target }), let i = ws.tabs.firstIndex(where: { $0 === tab }) else { return }
        let follow = ws === selected && ws.selectedTab === tab, partner = ws.partner(of: tab)
        ws.tabs.remove(at: i)
        if ws.selectedTabID == tab.id { ws.selectedTabID = (partner ?? ws.tabs[safe: min(i, ws.tabs.count - 1)])?.id }
        target.tabs.append(tab)
        ws.tidyPairs()
        if ws.tabs.isEmpty { workspaces.removeAll { $0 === ws } }
        if follow { select(tab) } else { changed() }
        onTabMoved?()
    }

    // MARK: Side by side

    enum Side { case left, right }

    /// Shows `tab` beside `shown`, on that side. Both are in this workspace; each leaves the pair it was in.
    func pair(_ tab: Tab, beside shown: Tab, on side: Side, select: Bool = true) {
        guard tab !== shown, let ws = workspace(of: shown), ws === workspace(of: tab) else { return }
        ws.pairs.removeAll { p in [tab.id, shown.id].contains(p.left) || [tab.id, shown.id].contains(p.right) }
        ws.tabs.removeAll { $0 === tab }
        guard let i = ws.tabs.firstIndex(where: { $0 === shown }) else { return }
        ws.tabs.insert(tab, at: side == .right ? i + 1 : i)
        ws.pairs.append(side == .right ? Workspace.Pair(left: shown.id, right: tab.id) : Workspace.Pair(left: tab.id, right: shown.id))
        ws.tidyPairs()
        if select { self.select(tab) } else { changed() }
    }

    /// Goes to the left or right one of the pair on screen.
    func selectSide(_ side: Side) -> Bool {
        guard let ws = selected, let shown = ws.selectedTab, let p = ws.pair(of: shown), let to = tab(side == .left ? p.left : p.right) else { return false }
        select(to)
        return true
    }

    /// A new tab beside the selected one, in the same folder. Only two side by side.
    @discardableResult
    func split(cwd: String? = nil, name: String? = nil, input: String? = nil) -> Tab? {
        guard let ws = selected, let shown = ws.selectedTab, ws.partner(of: shown) == nil else { return nil }
        let tab = newTab(in: ws, cwd: cwd ?? shown.cwd, name: name, input: input, select: false)
        pair(tab, beside: shown, on: .right)
        return tab
    }

    func separate(_ tab: Tab) {
        guard let ws = workspace(of: tab), ws.pair(of: tab) != nil else { return }
        ws.pairs.removeAll { $0.left == tab.id || $0.right == tab.id }
        changed()
    }

    func setRatio(_ ws: Workspace, of tab: Tab, _ ratio: Double) {
        guard let i = ws.pairs.firstIndex(where: { $0.left == tab.id || $0.right == tab.id }), ws.pairs[i].ratio != ratio else { return }
        ws.pairs[i].ratio = ratio
        app.saveSoon()
    }

    /// A click in the other half makes that tab the selected one. Nothing else moves.
    func focus(_ tab: Tab) {
        guard let ws = workspace(of: tab), ws.selectedTabID != tab.id, let shown = ws.selectedTab, ws.partner(of: shown) === tab else { return }
        ws.selectedTabID = tab.id
        changed()
    }

    func setLabel(_ ws: Workspace, _ label: Label?) { ws.label = label; changed() }

    func setUnread(_ tab: Tab, _ on: Bool) {
        guard tab.unread != on else { return }
        tab.unread = on
        changed()
    }

    // MARK: Closing

    func close(_ tab: Tab) {
        guard !app.quitting, let ws = workspace(of: tab), let i = ws.tabs.firstIndex(where: { $0 === tab }),
              let wi = workspaces.firstIndex(where: { $0 === ws }) else { return }
        if ws.tabs.count == 1 { return close(ws) }
        var saved = closing(ws)
        saved.tabs = [saved.tabs[i]]
        app.remember(ClosedItem(workspace: saved, workspaceIndex: wi, tabIndex: i, windowID: id))
        let partner = ws.partner(of: tab)
        ws.tabs.remove(at: i)
        ws.tidyPairs()
        onTabRemoved?(tab)
        if ws.selectedTabID == tab.id {
            // The other half takes the whole place.
            ws.selectedTabID = (partner ?? ws.tabs[min(i, ws.tabs.count - 1)]).id
            if ws === selected { onSelect?() }
        }
        changed()
    }

    func close(_ ws: Workspace) {
        guard !app.quitting, let i = workspaces.firstIndex(where: { $0 === ws }) else { return }
        // If there is another window, close this one instead of leaving it empty.
        if workspaces.count == 1, app.stores.count > 1 { return app.close(self) }
        app.remember(ClosedItem(workspace: closing(ws), workspaceIndex: i, tabIndex: nil, windowID: id))
        let wasSelected = ws === selected
        workspaces.remove(at: i)
        ws.tabs.forEach { onTabRemoved?($0) }
        if workspaces.isEmpty {
            newWorkspace()
            onLastClosed?()
        } else if wasSelected {
            select(workspaces[min(i, workspaces.count - 1)])
        } else {
            changed()
        }
    }

    /// A Claude that ended shortly before closing (/exit, then close the tab) also resumes when reopened. One that ended long ago means the tab was used as a shell.
    private func closing(_ ws: Workspace) -> SavedWorkspace {
        var s = SavedWindow(id: id, workspaces: [snapshot(ws)])
        s.revive { Date().timeIntervalSince($0) < 600 }
        return s.workspaces[0]
    }

    /// The window was closed. Empty it so late callbacks cannot bring it back.
    func empty() {
        let gone = allTabs
        workspaces = []
        gone.forEach { onTabRemoved?($0) }
    }

    func putBack(_ s: SavedTab, in ws: Workspace, at i: Int) {
        let tab = restore(s)
        ws.tabs.insert(tab, at: ws.insertionIndex(i))
        select(tab)
    }

    func putBack(_ s: SavedWorkspace, at i: Int) {
        let ws = restore(s)
        workspaces.insert(ws, at: min(i, workspaces.count))
        select(ws)
    }

    // MARK: Saving and restoring

    /// With closing, in the form used for reopening (see `closing`). `quitting`: also the commands that start again (`Tab.again`), read while they still run.
    func snapshot(closing: Bool = false, quitting: Bool = false) -> SavedWindow {
        SavedWindow(id: id, workspaces: workspaces.map { closing ? self.closing($0) : snapshot($0, quitting: quitting) }, selectedID: selectedID, sidebarWidth: sidebarWidth, sidebarHidden: sidebarHidden, frame: frame)
    }

    private func snapshot(_ ws: Workspace, quitting: Bool = false) -> SavedWorkspace {
        SavedWorkspace(id: ws.id, ref: ws.ref, customName: ws.customName,
                       tabs: ws.tabs.map { SavedTab(id: $0.id, customName: $0.customName, title: $0.title, cwd: $0.cwd, unread: $0.unread, session: $0.session, again: quitting ? $0.again : nil) },
                       selectedTabID: ws.selectedTabID, notes: ws.notes.isEmpty ? nil : ws.notes, label: ws.label?.rawValue, pairs: ws.pairs.isEmpty ? nil : ws.pairs)
    }

    private func restore(_ s: SavedWorkspace) -> Workspace {
        let ws = Workspace(id: app.workspace(s.id) == nil && workspace(s.id) == nil ? s.id : UUID(), ref: s.ref, customName: s.customName)
        ws.tabs = s.tabs.map(restore)
        // A tab may get a new id when its old one is taken.
        let ids = Dictionary(zip(s.tabs.map(\.id), ws.tabs.map(\.id)), uniquingKeysWith: { a, _ in a })
        ws.pairs = (s.pairs ?? []).compactMap { p in ids[p.left].flatMap { l in ids[p.right].map { Workspace.Pair(left: l, right: $0, ratio: min(max(p.ratio, 0.15), 0.85)) } } }
        ws.tidyPairs()
        ws.selectedTabID = ws.tabs.first { $0.id == s.selectedTabID }?.id ?? ws.tabs.first?.id
        ws.notes = s.notes ?? [:]
        ws.label = s.label.flatMap(Label.init)
        return ws
    }

    private func restore(_ s: SavedTab) -> Tab {
        let tab = Tab(id: app.tab(s.id) == nil && tab(s.id) == nil ? s.id : UUID(), cwd: s.cwd, customName: s.customName)
        tab.title = s.title
        tab.unread = s.unread
        if let session = s.session, session.endedAt == nil, !app.launching || app.resumeClaude || app.updated {
            // Keep sessions we cannot open yet (the previous Claude is still going down). Dropping them means they never come back.
            tab.session = session
            if let cmd = ClaudeResume.command(session) {
                tab.cwd = session.cwd
                tab.startInput = cmd
            }
        }
        // Only when the app starts: a tab closed and reopened by hand was closed to stop what ran there.
        if tab.startInput == nil, app.launching, let again = s.again { tab.startInput = again }
        return tab
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension Optional where Wrapped == String {
    var trimmedOrNil: String? {
        guard let t = self?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}

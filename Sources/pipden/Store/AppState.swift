import AppKit

/// One per app: the windows (one `Store` each), settings, closed items, saving. However many windows there are, there is one state.json.
@MainActor
final class AppState {
    private(set) var stores: [Store] = []
    /// The window used last. Menus and commands act on it.
    var currentID: UUID? { didSet { if currentID != oldValue { saveSoon() } } }
    var current: Store { stores.first { $0.id == currentID } ?? stores[0] }
    private var closed: [ClosedItem] = []
    private var lastRef = 0

    /// Ask before quitting. On by default.
    var confirmQuit = true { didSet { saveSoon() } }
    /// Ask before closing a tab or workspace. Even when off, we ask if something is working.
    var confirmClose = true { didSet { saveSoon() } }
    /// Show content in notifications. When off, only the session name appears.
    var notifyBody = true { didSet { saveSoon() } }
    /// Appearance: nil follows the system, "light" and "dark" are fixed.
    var look: String? { didSet { NSApp.appearance = look.flatMap { NSAppearance(named: $0 == "dark" ? .darkAqua : .aqua) }; saveSoon() } }
    /// Sidebar character: nil follows Dot Buddy, otherwise the character's folder name ("pip" is the built-in one).
    var chara: String? { didSet { onChara?(); saveSoon() } }
    /// Resume Claude conversations when the app starts. When off, their tabs open as plain shells.
    var resumeClaude = true { didSet { saveSoon() } }
    /// Show Claude's and Codex's limits at the bottom of the sidebar. On by default.
    var usageClaude = true { didSet { onUsage?(); saveSoon() } }
    var usageCodex = true { didSet { onUsage?(); saveSoon() } }
    /// In front of the name of a Claude or Codex tab: their logos (false, the default) or the Dot Buddy icons.
    var dotIcons = false { didSet { AgentMark.dots = dotIcons; onTabIcons?(); saveSoon() } }
    /// This launch follows an update. Whatever the setting says, what was open comes back: the user did not quit.
    private(set) var updated = false
    static let updatedMark = Files.dir.appendingPathComponent("updated")
    /// Look for and install new versions. nil: not asked yet.
    var autoUpdate: Bool? { didSet { saveSoon() } }
    /// Accept `pipden` commands from programs that were not started in a tab.
    var allowOutside = Env.isTest { didSet { saveSoon() } }
    /// Restoring at launch, not reopening something the user just closed.
    private(set) var launching = false

    var onChara: (() -> Void)?
    var onUsage: (() -> Void)?
    var onTabIcons: (() -> Void)?
    /// A window was added. The flag says whether to bring it to the front.
    var onOpen: ((Store, Bool) -> Void)?
    var onClose: ((Store) -> Void)?
    /// Something in this window was reopened. Bring it to the front.
    var onFocus: ((Store) -> Void)?

    private var saveWork: DispatchWorkItem?
    private(set) var quitting = false
    private var lastHistory = Date()

    // MARK: Lookup across all windows

    var workspaces: [Workspace] { stores.flatMap(\.workspaces) }
    var allTabs: [Tab] { stores.flatMap(\.allTabs) }
    var unreadCount: Int { allTabs.filter(\.unread).count }
    func workspace(_ id: UUID) -> Workspace? { workspaces.first { $0.id == id } }
    func tab(_ id: UUID) -> Tab? { allTabs.first { $0.id == id } }
    func store(of tab: Tab) -> Store? { stores.first { $0.workspace(of: tab) != nil } }
    func store(of ws: Workspace) -> Store? { stores.first { $0.workspaces.contains { $0 === ws } } }
    func workspace(of tab: Tab) -> Workspace? { stores.lazy.compactMap { $0.workspace(of: tab) }.first }

    func newRef() -> Int { lastRef += 1; return lastRef }

    // MARK: Opening and closing windows

    /// New window. The sidebar starts with the same width as the current window's.
    @discardableResult
    func openWindow(cwd: String?, name: String? = nil, input: String? = nil, focus: Bool = true) -> Store {
        let from = current, s = Store(app: self)
        (s.sidebarWidth, s.sidebarHidden) = (from.sidebarWidth, from.sidebarHidden)
        s.newWorkspace(cwd: cwd, name: name, input: input)
        stores.append(s)
        onOpen?(s, focus)
        saveSoon()
        return s
    }

    /// Closes a window with everything in it. The last window is never closed here (the window itself hides the app instead).
    func close(_ s: Store) {
        guard !quitting, stores.count > 1, let i = stores.firstIndex(where: { $0 === s }) else { return }
        let saved = s.snapshot(closing: true)
        remember(ClosedItem(workspace: saved.workspaces[0], workspaceIndex: 0, tabIndex: nil, windowID: s.id, window: saved))
        stores.remove(at: i)
        s.empty()
        onClose?(s)
        saveSoon()
    }

    func remember(_ item: ClosedItem) { closed = (closed + [item]).suffix(50) }

    /// Reopens the last closed item where it was. If Claude was running there, its conversation resumes.
    @discardableResult
    func reopen() -> Bool {
        guard let item = closed.popLast() else { return false }
        if let w = item.window {
            let s = Store(app: self, saved: w)
            stores.append(s)
            onOpen?(s, true)
        } else if let ti = item.tabIndex, let ws = workspace(item.workspace.id), let s = store(of: ws) {
            s.putBack(item.workspace.tabs[0], in: ws, at: ti)
            onFocus?(s)
        } else {
            let s = stores.first { $0.id == item.windowID } ?? current
            s.putBack(item.workspace, at: item.workspaceIndex)
            onFocus?(s)
        }
        saveSoon()
        return true
    }

    // MARK: Saving and restoring

    /// Once at launch. Restores the previous state if there is one.
    func load() {
        updated = (try? FileManager.default.removeItem(at: Self.updatedMark)) != nil
        Files.keepHistory()
        if let s = Files.loadState(), !s.workspaces.isEmpty {
            // A Claude that disappeared within 30 seconds before the app ended was not quit by the user; it went down with the app (a reboot kills Claude first).
            let lastAlive = (try? FileManager.default.attributesOfItem(atPath: Files.alive.path)[.modificationDate]) as? Date ?? .distantPast
            var all = [SavedWindow(id: s.windowID ?? UUID(), workspaces: s.workspaces, selectedID: s.selectedID, sidebarWidth: s.sidebarWidth, sidebarHidden: s.sidebarHidden, frame: s.frame)] + (s.windows ?? [])
            for i in all.indices { all[i].revive { $0 > lastAlive.addingTimeInterval(-30) } }
            Files.claudeDirs += (s.claudeDirs ?? []).filter { FileManager.default.fileExists(atPath: $0) }
            // Only right after the app ended. Later, a session that is running is simply open in another terminal.
            if lastAlive.timeIntervalSinceNow > -20 { ClaudeResume.waitForDying(Set(all.flatMap(\.workspaces).flatMap(\.tabs).compactMap { $0.session?.endedAt == nil ? $0.session?.id : nil })) }
            lastRef = s.nextRef - 1
            closed = s.closed
            confirmQuit = s.confirmQuit ?? true
            confirmClose = s.confirmClose ?? true
            notifyBody = s.notifyBody ?? true
            resumeClaude = s.resumeClaude ?? true
            usageClaude = s.usageClaude ?? true
            usageCodex = s.usageCodex ?? true
            dotIcons = s.dotIcons ?? false
            AgentMark.dots = dotIcons
            autoUpdate = s.autoUpdate
            allowOutside = s.allowOutside ?? true   // saved before this setting existed: it was allowed
            look = s.look
            chara = s.chara
            // Add them one at a time so no two workspaces or tabs end up with the same id.
            launching = true
            for w in all where w.workspaces.contains(where: { !$0.tabs.isEmpty }) { stores.append(Store(app: self, saved: w)) }
            launching = false
            currentID = s.activeWindow
        }
        if stores.isEmpty {
            let s = Store(app: self)
            s.newWorkspace()
            stores = [s]
        }
        saveSoon()
    }

    func saveSoon() {
        // Never postpone a pending save. Even with constant changes we save every 0.5 seconds.
        guard !quitting, saveWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.saveWork = nil
            self?.saveNow()
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func saveNow(quitting: Bool = false) {
        let all = stores.map { $0.snapshot(quitting: quitting) }
        guard let first = all.first, !first.workspaces.isEmpty else { return }
        // The first window goes where older versions keep theirs, so going back to one still works.
        Files.save(SavedState(workspaces: first.workspaces, selectedID: first.selectedID, closed: closed, nextRef: lastRef + 1,
                              sidebarWidth: first.sidebarWidth, sidebarHidden: first.sidebarHidden, confirmQuit: confirmQuit, confirmClose: confirmClose,
                              notifyBody: notifyBody, resumeClaude: resumeClaude, autoUpdate: autoUpdate, allowOutside: allowOutside,
                              claudeDirs: Files.claudeDirs.count > 1 ? Array(Files.claudeDirs.dropFirst()) : nil, look: look, chara: chara, usageClaude: usageClaude, usageCodex: usageCodex, dotIcons: dotIcons,
                              windowID: first.id, frame: first.frame, windows: all.count > 1 ? Array(all.dropFirst()) : nil, activeWindow: all.count > 1 ? current.id : nil))
    }

    /// The app is quitting. Tabs that disappear after this do not change the saved state.
    func prepareToQuit() {
        guard !quitting else { return }
        saveWork?.cancel()
        saveNow(quitting: true)
        heartbeat()
        quitting = true
    }

    func heartbeat() {
        guard !quitting else { return }
        try? Data().write(to: Files.alive)
        if Date().timeIntervalSince(lastHistory) > 3600 {
            lastHistory = Date()
            Files.keepHistory()
        }
    }
}

import AppKit

/// The open windows, plus everything that is not tied to one window: starting tabs one by one, Claude state, notifications.
@MainActor
final class Windows {
    let state: AppState
    let notifier: Notifier
    private(set) var all: [MainWindow] = []
    private let watch = ClaudeWatch()
    private let statusFiles = StatusFiles()
    let hints = Hints()
    private(set) lazy var visits = Visits { [weak self] in self?.all ?? [] }
    /// Account of the Claude seen last. Kept when the selected tab has none.
    var account: StatusLine.Account?
    /// A new version that can be installed. Shown above the character.
    var update: String? { didSet { all.forEach { $0.sidebar.show(update: update) } } }
    var onUpdate: (() -> Void)?
    /// Claudes that just stopped. Notify only if they are still stopped a moment later.
    private var settling: [UUID: DispatchWorkItem] = [:]
    private var waiting: [Tab] = [], creating = false
    /// Window picked while the app was in the background. It comes up when the app is activated.
    private var wanted: (window: MainWindow, at: Date)?
    /// A test run never takes the screen or the focus.
    private let quiet = Env.isTest

    var current: MainWindow { all.first { $0.store === state.current } ?? all[0] }
    func window(of tab: Tab) -> MainWindow? { state.store(of: tab).flatMap { s in all.first { $0.store === s } } }

    init(state: AppState, notifier: Notifier) {
        (self.state, self.notifier) = (state, notifier)
        state.onOpen = { [weak self] s, focus in self?.open(s, focus: focus) }
        state.onClose = { [weak self] in self?.closed($0) }
        state.onFocus = { [weak self] s in self?.all.first { $0.store === s }.map { self?.bring($0) } }
        state.onChara = { [weak self] in self?.all.forEach { $0.sidebar.dress() } }
        notifier.onOpen = { [weak self] id in
            guard let self, let tab = state.tab(id), let w = window(of: tab) else { return }
            w.store.select(tab)
            NSApp.activate()
            bring(w)
        }
        hints.count = { [weak self] kind in
            guard let s = self?.state.current else { return 0 }
            return kind == .workspaces ? s.workspaces.count : s.selected?.tabs.count ?? 0
        }
        hints.onNumber = { [weak self] kind, n in
            guard let s = self?.state.current else { return }
            kind == .workspaces ? s.selectWorkspace(number: n) : s.selectTab(number: n)
        }
        hints.onChange = { [weak self] kind in
            guard let self else { return }
            // Numbers act on the current window, so only that one shows them.
            for w in all {
                w.sidebar.hinting = kind == .workspaces && w === current
                w.tabs.hinting = kind == .tabs && w === current
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.all.forEach { $0.screensChanged() } }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let w = self.wanted, Date().timeIntervalSince(w.at) < 5 { self.bring(w.window) }
                self.wanted = nil
                self.current.markSeen()
            }
        }
    }

    /// For testing: other screens than the real ones.
    var screens: () -> [(frame: NSRect, visible: NSRect)] = { NSScreen.screens.map { ($0.frame, $0.visibleFrame) } }

    /// Once at launch. Opens every saved window and puts the last used one in front.
    func start() {
        statusFiles.onChange = { [weak self] in self?.all.forEach { $0.showStatus() } }
        statusFiles.start()
        _ = visits
        let last = state.current
        for s in state.stores { open(s, focus: false) }
        state.currentID = last.id
        bring(current)
        if !quiet {
            current.window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
        watch.onSessions = { [weak self] in self?.apply($0) }
        watch.onUsageFiles = { [weak self] in self?.applyUsage() }
        watch.quietTTYs = { [weak self] in self?.state.allTabs.filter { $0.claude == nil }.compactMap { $0.view?.tty } ?? [] }
        watch.onDir = { [weak self] in self?.state.saveSoon() }
        watch.start()
    }

    // MARK: Windows

    private func open(_ s: Store, focus: Bool) {
        let before = all.isEmpty ? nil : current
        let w = MainWindow(store: s, app: self)
        all.append(w)
        w.start(like: before)
        waiting += s.allTabs.filter { $0.pane == nil }
        if !creating { createNext() }
        applyUsage()
        if focus { return bring(w) }
        if let before { w.window.order(.below, relativeTo: before.window.windowNumber) } else { w.window.orderBack(nil) }
    }

    private func closed(_ s: Store) {
        guard let i = all.firstIndex(where: { $0.store === s }) else { return }
        let w = all.remove(at: i)
        if wanted?.window === w { wanted = nil }
        w.window.delegate = nil
        // Decide before closing: the next window is the one right behind on screen.
        if state.currentID == s.id {
            state.currentID = NSApp.orderedWindows.lazy.compactMap { o in self.all.first { $0.window === o } }.first?.store.id ?? state.stores.first?.id
        }
        w.window.close()
        badge()
        if !quiet, NSApp.isActive { bring(current) }
    }

    /// Makes this the current window and puts it in front. If the app is in the background, only the window order changes.
    func bring(_ w: MainWindow) {
        let before = current
        state.currentID = w.store.id
        if quiet {
            w.window.orderBack(nil)
        } else if NSApp.isActive || !before.window.isVisible {
            w.window.makeKeyAndOrderFront(nil)
        } else if before !== w {
            w.window.order(.above, relativeTo: before.window.windowNumber)
            wanted = (w, Date())
        }
        w.focusTerminal()
    }

    /// Go to an unread tab, looking in the current window first.
    func showUnread() {
        guard let t = current.store.allTabs.first(where: \.unread) ?? state.allTabs.first(where: \.unread), let w = window(of: t) else { return }
        w.store.select(t)
        bring(w)
    }

    /// The dock icon was clicked.
    func reopen() {
        let w = current.window.isMiniaturized ? all.first { $0.window.isVisible } ?? current : current
        w.window.makeKeyAndOrderFront(nil)
    }

    // MARK: Starting tabs

    func isWaiting(_ tab: Tab) -> Bool { waiting.contains { $0 === tab } }

    /// Restored tabs start one by one. Twenty Claudes starting at once freeze the Mac.
    private func createNext() {
        while let t = waiting.first, t.pane != nil || window(of: t) == nil { waiting.removeFirst() }
        creating = !waiting.isEmpty
        guard creating else { return }
        let tab = waiting.removeFirst()
        window(of: tab)?.makePane(tab)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.createNext() }
    }

    func forget(_ tab: Tab) {
        settling.removeValue(forKey: tab.id)?.cancel()
        notifier.clear(tab.id)
    }

    /// Tells the status line script which terminals are ours.
    func syncStatus(_ claudes: Set<Int32>? = nil) { statusFiles.sync(ttys: state.allTabs.compactMap { $0.view?.tty }, claudes: claudes) }
    /// Claude and its files end with the app.
    func quit() { statusFiles.clear() }

    func badge() { notifier.badge(state.unreadCount) }

    // MARK: Claude state

    private func apply(_ sessions: [LiveSession]) {
        guard !state.quitting else { return }
        syncStatus(Set(sessions.map(\.pid)))
        let byTTY = Dictionary(sessions.filter { $0.job == nil }.map { ($0.tty, $0) }, uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
        var dirty: Set<UUID> = []
        for tab in state.allTabs {
            tab.view?.pollDirectory()
            let live = tab.view?.tty.flatMap { byTTY[$0] }
            let next = live.map { ClaudeState(phase: Self.phase($0.status), sessionID: $0.id, pid: $0.pid, name: $0.name, remote: $0.remote, shells: $0.status == "shell", jobPid: $0.jobPid) }
            guard next != tab.claude else { continue }
            let before = tab.claude
            tab.claude = next
            state.store(of: tab).map { _ = dirty.insert($0.id) }
            if let live, let next {
                // Clear the same session from any other tab that still has it, or it would open twice on the next launch.
                for t in state.allTabs where t !== tab && t.claude == nil && t.session?.id == live.id { t.session = nil }
                if tab.session?.id != live.id || tab.session?.endedAt != nil || before?.pid != live.pid || before?.remote != live.remote {
                    let cwd = tab.session?.id == live.id ? tab.session!.cwd : live.cwd
                    let (args, env) = ClaudeWatch.launch(of: live.pid)
                    tab.session = SavedSession(id: live.id, cwd: cwd, flags: ClaudeResume.keptFlags(args) + (live.remote ? ["--remote-control"] : []),
                                               codeMode: env.isEmpty ? nil : env.contains("CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1"), configDir: live.dir == Files.claudeDirs[0] ? nil : live.dir)
                }
                if let before, before.pid == next.pid, before.phase != next.phase { phaseChanged(tab, from: before.phase, to: next.phase) }
            } else if let before {
                // Claude deletes its file when it ends. Still there: it was killed, and left the terminal as it was.
                if Files.claudeDirs.contains(where: { FileManager.default.fileExists(atPath: "\($0)/sessions/\(before.pid).json") }) { tab.view?.tidy(crashed: true) }
                tab.session?.endedAt = Date()
                settling.removeValue(forKey: tab.id)?.cancel()
            }
        }
        for s in state.stores where dirty.contains(s.id) { s.changed() }
    }

    private static func phase(_ s: String) -> ClaudeState.Phase {
        switch s {
        case "busy": .running
        case "waiting": .ask
        default: .idle  // "idle", "shell", and states we do not know yet: a wrong "ask" would notify.
        }
    }

    /// Notify when Claude stops working or starts asking. It sometimes continues right away, so wait 1.5 seconds.
    private func phaseChanged(_ tab: Tab, from: ClaudeState.Phase, to: ClaudeState.Phase) {
        settling.removeValue(forKey: tab.id)?.cancel()
        guard to != .running, !(from == .ask && to == .idle) else { return }
        let work = DispatchWorkItem { [weak self, weak tab] in
            guard let self, let tab, let c = tab.claude, c.phase == to else { return }
            settling[tab.id] = nil
            let body = to == .ask ? L("Waiting for your answer") : ClaudeResume.lastReply(c.sessionID, cwd: tab.session?.cwd ?? tab.cwd) ?? L("Finished")
            notify(tab, title: sessionName(tab), body: body)
        }
        settling[tab.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (to == .ask ? 0.3 : 1.5), execute: work)
    }

    func applyUsage() {
        let usage = ClaudeWatch.readUsage()
        all.forEach { $0.sidebar.show(usage) }
        // Counted for the tab of that Claude and for its workspace.
        func count(_ kind: String) -> [UUID: Int] {
            ClaudeWatch.liveFiles(kind).reduce(into: [:]) { n, f in
                let tab = state.allTabs.first { $0.claude?.pid == f.pid || $0.claude?.jobPid == f.pid }
                for id in [tab?.id, tab.flatMap { state.workspace(of: $0)?.id } ?? f.workspace].compactMap({ $0 }) { n[id, default: 0] += 1 }
            }
        }
        let subs = count("sub"), bgs = count("bg")
        for s in state.stores {
            var dirty = false
            for ws in s.workspaces {
                let sub = subs[ws.id] ?? 0, bg = bgs[ws.id] ?? 0
                if ws.subagents != sub || ws.shells != bg { (ws.subagents, ws.shells, dirty) = (sub, bg, true) }
                for t in ws.tabs {
                    let sub = subs[t.id] ?? 0, bg = bgs[t.id] ?? 0
                    if t.subagents != sub || t.shells != bg { (t.subagents, t.shells, dirty) = (sub, bg, true) }
                }
            }
            if dirty { s.changed() }
        }
    }

    // MARK: Notifications

    private func isWatching(_ tab: Tab) -> Bool {
        guard NSApp.isActive, current.window.isKeyWindow, let ws = current.store.selected, let shown = ws.selectedTab else { return false }
        // The tab beside it is on screen too.
        return tab === shown || tab === ws.partner(of: shown)
    }

    func notify(_ tab: Tab, title: String, body: String, desktop: Bool = true) {
        guard !isWatching(tab) else { return }
        state.store(of: tab)?.setUnread(tab, true)
        guard desktop else { return }
        // With content turned off, the title becomes the session name too: a title sent by a program may carry content.
        if state.notifyBody { notifier.post(title: title, body: body, tab: tab.id) } else { notifier.post(title: sessionName(tab), body: "", tab: tab.id) }
    }

    private func sessionName(_ tab: Tab) -> String {
        tab.customName ?? state.workspace(of: tab)?.customName ?? tab.claude?.name ?? tab.name
    }
}

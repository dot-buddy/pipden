import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    let notifier = Notifier()
    private(set) var windows: Windows!
    private(set) var settings: Settings!
    private(set) lazy var updater = Updater(state: state, notifier: notifier)
    /// The current window.
    var main: MainWindow { windows.current }
    var store: Store { state.current }
    private var server: ControlServer?
    private var beat: Timer?
    private var sigterm: DispatchSourceSignal?

    func applicationWillFinishLaunching(_ note: Notification) {
        // macOS watches the focused text view to offer one-time codes from Mail and
        // Messages ("Fill code from Mail"). A terminal has no use for that popup.
        // AppKit reads NSAutoFillHeuristicsEnabled on macOS 27 and
        // NSAutoFillHeuristicControllerEnabled on macOS 26 (the key Ghostty sets).
        UserDefaults.standard.register(defaults: [
            "NSAutoFillHeuristicsEnabled": false,
            "NSAutoFillHeuristicControllerEnabled": false,
        ])
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // Two running copies would overwrite each other's state file.
        if ControlServer.isAlive(Files.socket.path) {
            NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").first { $0 != .current }?.activate()
            exit(0)
        }
        guard GhosttyApp.shared.app != nil else {
            let a = NSAlert()
            a.messageText = L("pipden could not start its terminal engine")
            a.informativeText = L("Reinstalling usually fixes this. Nothing you had open was changed.")
            a.window.preventsApplicationTerminationWhenModal = false
            a.runModal()
            exit(1)
        }
        state.load()
        windows = Windows(state: state, notifier: notifier)
        settings = Settings(state: state)
        NSApp.mainMenu = makeMenu()
        server = ControlServer(path: Files.socket.path) { [unowned self] req, inside in Commands(app: self).run(req, inside: inside) }
        server?.start()
        notifier.start()
        windows.start()
        GhosttyApp.showProblems()
        Drafts.restore(state)
        updater.note = { [unowned self] in quitNote() }
        updater.quit = { [unowned self] in mustQuit = true; NSApp.terminate(nil) }
        updater.onNews = { [unowned self] in windows.update = $0 }
        windows.onUpdate = { [unowned self] in updater.checkNow() }
        updater.start()

        state.heartbeat()
        beat = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.state.heartbeat() }
        }
        // Save even when ended with kill.
        signal(SIGTERM, SIG_IGN)
        sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm?.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.mustQuit = true }
            NSApp.terminate(nil)
        }
        sigterm?.resume()
    }

    /// Never ask on kill, logout or restart: asking would keep the Mac from shutting down.
    private var mustQuit = false

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        let why = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: kAEQuitReason)
        if state.confirmQuit, !mustQuit, why == nil {
            let a = NSAlert()
            a.messageText = L("Quit pipden?")
            a.informativeText = quitNote()
            a.addButton(withTitle: L("Quit"))
            a.addButton(withTitle: L("Cancel"))
            a.showsSuppressionButton = true
            a.suppressionButton?.title = L("Don't ask again")
            a.window.preventsApplicationTerminationWhenModal = false
            if !Env.isTest { NSApp.activate() }
            guard a.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            if a.suppressionButton?.state == .on { state.confirmQuit = false }
        }
        state.prepareToQuit()
        return .terminateNow
    }

    /// What quitting interrupts. Programs in shells (recordings and so on) do not come back, so name them.
    private func quitNote() -> String {
        let working = state.allTabs.compactMap(\.claude).filter { $0.phase == .running }, busy = working.count
        let others = state.allTabs.flatMap(\.stopping), again = state.allTabs.compactMap(\.again)
        var lines: [String] = []
        if busy > 0 { lines.append(L("\(MainWindow.agents(working)) sessions working: \(busy). Their current replies will be cut off.")) }
        if !others.isEmpty { lines.append(L("These programs will stop: \(others.joined(separator: ", "))")) }
        if !again.isEmpty { lines.append(L("These start again when you reopen pipden: \(again.joined(separator: ", "))")) }
        lines.append(L("Tabs and Claude or Codex conversations come back when you reopen pipden."))
        return lines.joined(separator: "\n")
    }

    func applicationWillTerminate(_ note: Notification) {
        state.prepareToQuit()
        server?.stop()
        state.allTabs.forEach { $0.view?.close() }
        windows.quit()
        updater.finish()
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        windows.reopen()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Menus

    private func makeMenu() -> NSMenu {
        // Look up the current window on every use.
        func menu(_ title: String, _ items: [NSMenuItem?]) -> NSMenuItem {
            let sub = NSMenu(title: title), item = NSMenuItem()
            items.forEach { sub.addItem($0 ?? .separator()) }
            item.submenu = sub
            return item
        }
        func plain(_ t: String, _ a: Selector, _ k: String, _ m: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = m
            return i
        }
        func term(_ t: String, _ k: String, _ action: String) -> NSMenuItem {
            ActionItem(t, key: k) { [unowned self] in store.selected?.selectedTab?.view?.perform(action) }
        }
        let settings = settings!
        let bar = NSMenu()
        let services = NSMenuItem(title: L("Services"), action: nil, keyEquivalent: "")
        services.submenu = NSMenu()
        NSApp.servicesMenu = services.submenu
        let updater = updater, update = ActionItem(updater.menuTitle) { updater.checkNow() }
        update.name = { updater.menuTitle }
        bar.addItem(menu("pipden", [
            ActionItem(L("About pipden")) { About.show() }, update, nil,
            ActionItem(L("Settings…"), key: ",") { settings.show() },
            ActionItem(L("Reload Config File"), key: ",", mods: [.command, .shift]) { GhosttyApp.shared.reloadConfig() }, nil,
            services, nil,
            plain(L("Hide pipden"), #selector(NSApplication.hide(_:)), "h"), plain(L("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            plain(L("Show All"), #selector(NSApplication.unhideAllApplications(_:)), ""), nil, plain(L("Quit pipden"), #selector(NSApplication.terminate(_:)), "q"),
        ]))
        bar.addItem(menu(L("File"), [
            ActionItem(L("New Window"), key: "n", mods: [.command, .shift]) { [unowned self] in state.openWindow(cwd: store.selected?.selectedTab?.cwd) },
            ActionItem(L("New Workspace"), key: "n") { [unowned self] in store.newWorkspace(cwd: store.selected?.selectedTab?.cwd) },
            ActionItem(L("New Tab"), key: "t") { [unowned self] in if let ws = store.selected { store.newTab(in: ws) } },
            ActionItem(L("Reopen Closed"), key: "t", mods: [.command, .shift]) { [unowned self] in if !state.reopen() { NSSound.beep() } },
            ActionItem(L("Split Right"), key: "d") { [unowned self] in if store.split() == nil { NSSound.beep() } },
            ActionItem(L("Unsplit"), key: "d", mods: [.command, .shift]) { [unowned self] in if let t = store.selected?.selectedTab, store.selected?.partner(of: t) != nil { store.separate(t) } else { NSSound.beep() } }, nil,
            ActionItem(L("Close Tab"), key: "w") { [unowned self] in if !settings.closeIfKey(), let t = store.selected?.selectedTab { main.askClose(t) } },
            ActionItem(L("Close Workspace"), key: "w", mods: [.command, .shift]) { [unowned self] in if !settings.closeIfKey(), let ws = store.selected { main.askClose(ws) } },
        ]))
        bar.addItem(menu(L("Edit"), [
            plain(L("Copy"), #selector(TerminalView.copy(_:)), "c"), plain(L("Paste"), #selector(TerminalView.paste(_:)), "v"),
            plain(L("Select All"), #selector(NSResponder.selectAll(_:)), "a"), nil,
            term(L("Find"), "f", "start_search"), term(L("Find Next"), "g", "navigate_search:next"),
            ActionItem(L("Find Previous"), key: "g", mods: [.command, .shift]) { [unowned self] in store.selected?.selectedTab?.view?.perform("navigate_search:previous") }, nil,
            term(L("Clear Screen"), "k", "clear_screen"),
        ]))
        bar.addItem(menu(L("View"), [
            ActionItem(L("Toggle Sidebar"), key: "b") { [unowned self] in store.sidebarHidden.toggle() }, nil,
            term(L("Bigger Text"), "+", "increase_font_size:1"), term(L("Smaller Text"), "-", "decrease_font_size:1"), term(L("Default Text Size"), "0", "reset_font_size"),
        ]))
        var go: [NSMenuItem?] = [
            ActionItem(L("Next Tab"), key: "]", mods: [.command, .shift]) { [unowned self] in store.stepTab(1) },
            ActionItem(L("Previous Tab"), key: "[", mods: [.command, .shift]) { [unowned self] in store.stepTab(-1) },
            ActionItem(L("Next Tab") + " ", key: "\t", mods: .control) { [unowned self] in store.stepTab(1) },
            ActionItem(L("Previous Tab") + " ", key: "\t", mods: [.control, .shift]) { [unowned self] in store.stepTab(-1) },
            ActionItem(L("Next Workspace"), key: "]", mods: [.command, .control]) { [unowned self] in store.stepWorkspace(1) },
            ActionItem(L("Previous Workspace"), key: "[", mods: [.command, .control]) { [unowned self] in store.stepWorkspace(-1) },
            ActionItem(L("Go to Unread Tab"), key: "u", mods: [.command, .shift]) { [unowned self] in windows.showUnread() },
            ActionItem(L("Left Side"), key: "\u{F702}", mods: [.command, .option]) { [unowned self] in if !store.selectSide(.left) { NSSound.beep() } },
            ActionItem(L("Right Side"), key: "\u{F703}", mods: [.command, .option]) { [unowned self] in if !store.selectSide(.right) { NSSound.beep() } },
            ActionItem(L("Rename Workspace"), key: "r", mods: [.command, .shift]) { [unowned self] in if let ws = store.selected { main.sidebar.rename(ws) } }, nil,
        ]
        for n in 1...9 { go.append(ActionItem(L("Workspace \(n)"), key: "\(n)") { [unowned self] in store.selectWorkspace(number: n) }) }
        for n in 1...9 { go.append(ActionItem(L("Tab \(n)"), key: "\(n)", mods: .control) { [unowned self] in store.selectTab(number: n) }) }
        bar.addItem(menu(L("Go"), go))
        // macOS adds the list of open windows here.
        let list = menu(L("Window"), [plain(L("Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"),
                                  plain(L("Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        bar.addItem(list)
        NSApp.windowsMenu = list.submenu
        let help = menu(L("Help"), [
            ActionItem(L("pipden Help")) { About.open("") }, ActionItem(L("Report a Problem")) { About.open("issues") }, nil,
            ActionItem(L("Open Source Licences")) { About.licences() },
        ])
        bar.addItem(help)
        NSApp.helpMenu = help.submenu
        return bar
    }
}

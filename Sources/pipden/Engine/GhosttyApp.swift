import AppKit
import GhosttyKit

/// The engine may call back on another thread. Run right away if already on main, otherwise hand over.
func onMain(_ body: @escaping @MainActor () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated(body)
    } else {
        DispatchQueue.main.async { MainActor.assumeIsolated(body) }
    }
}

/// The single libghostty app (config + event loop). Each terminal is a TerminalView.
@MainActor
final class GhosttyApp {
    static let shared = GhosttyApp()

    private(set) var app: ghostty_app_t?
    private var config: ghostty_config_t?

    private init() {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("ghostty").path,
           FileManager.default.fileExists(atPath: res) {
            setenv("GHOSTTY_RESOURCES_DIR", res, 1)
        }
        guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
            NSLog("pipden: ghostty_init failed")
            return
        }
        config = Self.loadConfig()

        var rt = ghostty_runtime_config_s()
        rt.userdata = nil
        rt.supports_selection_clipboard = false
        rt.wakeup_cb = { _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let app = GhosttyApp.shared.app { ghostty_app_tick(app) }
                }
            }
        }
        rt.action_cb = { _, target, action in GhosttyApp.handle(target: target, action: action) }
        rt.read_clipboard_cb = { ud, kind, state in
            guard kind == GHOSTTY_CLIPBOARD_STANDARD, let view = TerminalView.from(ud) else { return false }
            guard let text = Clipboard.read() else { return false }
            let bits = UInt(bitPattern: state)
            onMain { view.completeClipboard(text, state: bits, confirmed: false) }
            return true
        }
        rt.confirm_read_clipboard_cb = { ud, str, state, request in
            guard let view = TerminalView.from(ud), let str else { return }
            let text = String(cString: str), bits = UInt(bitPattern: state)
            onMain { view.confirmClipboardRead(text, state: bits, isPaste: request == GHOSTTY_CLIPBOARD_REQUEST_PASTE) }
        }
        rt.write_clipboard_cb = { ud, kind, content, count, confirm in
            guard kind == GHOSTTY_CLIPBOARD_STANDARD, let content, count > 0 else { return }
            let items = UnsafeBufferPointer(start: content, count: count)
            // Several forms of the same selection arrive (text/plain, text/html). Use only plain text.
            let pick = items.first { $0.mime.map { String(cString: $0) } == "text/plain" } ?? items[0]
            guard let data = pick.data else { return }
            let text = String(cString: data)
            let view = TerminalView.from(ud)
            onMain {
                if confirm { view?.confirmClipboardWrite(text) } else { Clipboard.write(text) }
            }
        }
        rt.close_surface_cb = { ud, _ in
            guard let view = TerminalView.from(ud) else { return }
            // A surface must not be freed inside the callback, so do it on the next turn.
            DispatchQueue.main.async { MainActor.assumeIsolated { view.onClose?() } }
        }
        app = ghostty_app_new(&rt, config)
        if app == nil { NSLog("pipden: ghostty_app_new failed") }

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if let a = GhosttyApp.shared.app { ghostty_app_set_focus(a, true) } }
        }
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if let a = GhosttyApp.shared.app { ghostty_app_set_focus(a, false) } }
        }
        nc.addObserver(forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if let a = GhosttyApp.shared.app { ghostty_app_keyboard_changed(a) } }
        }
    }

    /// Mistakes in the config files, from the last time they were read.
    private(set) static var problems: [String] = []
    static func showProblems() {
        guard !problems.isEmpty, !Env.isTest else { return }
        let a = NSAlert()
        a.messageText = L("Some lines of the config file were skipped")
        a.informativeText = problems.prefix(8).joined(separator: "\n")
        a.ask { _ in }
    }

    func reloadConfig() {
        guard let app, let fresh = Self.loadConfig() else { return }
        defer { DispatchQueue.main.async { Self.showProblems() } }
        let old = config
        config = fresh
        ghostty_app_update_config(app, fresh)
        if let old { ghostty_config_free(old) }
    }

    private static func loadConfig() -> ghostty_config_t? {
        guard let cfg = ghostty_config_new() else { return nil }
        let user = NSHomeDirectory() + "/.config/pipden/config.ghostty"
        for path in [Bundle.main.path(forResource: "config", ofType: "ghostty"), user, Theme.file.path] as [String?] {
            guard let path, FileManager.default.fileExists(atPath: path) else { continue }
            ghostty_config_load_file(cfg, path)
        }
        // Files the user's own file includes (config-file = …).
        ghostty_config_load_recursive_files(cfg)
        ghostty_config_finalize(cfg)
        let problems = (0..<ghostty_config_diagnostics_count(cfg)).map { String(cString: ghostty_config_get_diagnostic(cfg, $0).message) }
        problems.forEach { NSLog("pipden: config error: %@", $0) }
        Self.problems = problems
        return cfg
    }

    /// Background colour at launch (light side). The engine only reports changes, so when we start in light mode we have to read it.
    var background: NSColor? { config.flatMap { Self.background(of: $0) } }

    private nonisolated static func background(of config: ghostty_config_t?) -> NSColor? {
        var c = ghostty_config_color_s()
        let key = "background"
        guard let config, ghostty_config_get(config, &c, key, UInt(key.utf8.count)) else { return nil }
        return NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }

    // MARK: What the engine asks the app to do

    private nonisolated static func handle(target: ghostty_target_s, action: ghostty_action_s) -> Bool {
        var view: TerminalView?
        if target.tag == GHOSTTY_TARGET_SURFACE, let s = target.target.surface {
            view = TerminalView.from(ghostty_surface_userdata(s))
        }
        let a = action.action
        switch action.tag {
        case GHOSTTY_ACTION_QUIT:
            DispatchQueue.main.async { NSApp.terminate(nil) }
        case GHOSTTY_ACTION_CLOSE_TAB, GHOSTTY_ACTION_CLOSE_WINDOW:
            // Closing through the engine shortcut (⌥⌘W). A person pressed it, so ask as with ⌘W.
            DispatchQueue.main.async { MainActor.assumeIsolated { view?.onAskClose?() } }
        case GHOSTTY_ACTION_SET_TITLE:
            guard let c = a.set_title.title else { return false }
            let title = String(cString: c)
            onMain { view?.onTitle?(title) }
        case GHOSTTY_ACTION_PWD:
            guard let c = a.pwd.pwd else { return false }
            let pwd = String(cString: c)
            onMain { view?.setPwd(pwd) }
        case GHOSTTY_ACTION_MOUSE_SHAPE:
            onMain { view?.setCursor(a.mouse_shape) }
        case GHOSTTY_ACTION_MOUSE_VISIBILITY:
            let visible = a.mouse_visibility == GHOSTTY_MOUSE_VISIBLE
            onMain { NSCursor.setHiddenUntilMouseMoves(!visible) }
        case GHOSTTY_ACTION_OPEN_URL:
            guard let p = a.open_url.url else { return false }
            let raw = String(decoding: UnsafeRawBufferPointer(start: p, count: Int(a.open_url.len)), as: UTF8.self)
            onMain { view?.openLink(raw) }
        case GHOSTTY_ACTION_MOUSE_OVER_LINK:
            let m = a.mouse_over_link
            let link = m.url.flatMap { m.len > 0 ? String(decoding: UnsafeRawBufferPointer(start: $0, count: Int(m.len)), as: UTF8.self) : nil }
            onMain { view?.onLink?(link.map(TerminalView.withoutLabel)) }
        case GHOSTTY_ACTION_RING_BELL:
            break
        case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
            let n = a.desktop_notification
            let title = n.title.map { String(cString: $0) } ?? "", body = n.body.map { String(cString: $0) } ?? ""
            onMain { view?.onNotify?(title, body) }
        case GHOSTTY_ACTION_SCROLLBAR:
            let s = a.scrollbar
            onMain { view?.onScroll?(Int(s.total), Int(s.offset), Int(s.len)) }
        case GHOSTTY_ACTION_START_SEARCH:
            let needle = a.start_search.needle.map { String(cString: $0) } ?? ""
            onMain { view?.onSearch?(.start(needle)) }
        case GHOSTTY_ACTION_END_SEARCH:
            onMain { view?.onSearch?(.end) }
        case GHOSTTY_ACTION_SEARCH_TOTAL:
            let n = Int(a.search_total.total)
            onMain { view?.onSearch?(.total(n)) }
        case GHOSTTY_ACTION_SEARCH_SELECTED:
            let n = Int(a.search_selected.selected)
            onMain { view?.onSearch?(.selected(n)) }
        case GHOSTTY_ACTION_SECURE_INPUT:
            let m = a.secure_input
            onMain { view?.setSecureInput(m == GHOSTTY_SECURE_INPUT_TOGGLE ? nil : m == GHOSTTY_SECURE_INPUT_ON) }
        case GHOSTTY_ACTION_RELOAD_CONFIG:
            // The engine calls this softly when light/dark changes: feeding the same config again switches the theme.
            let soft = a.reload_config.soft
            onMain {
                let me = GhosttyApp.shared
                if !soft, let fresh = loadConfig() {
                    if let old = me.config { ghostty_config_free(old) }
                    me.config = fresh
                }
                guard let cfg = me.config else { return }
                if let s = view?.surface { ghostty_surface_update_config(s, cfg) }
                else if let app = me.app { ghostty_app_update_config(app, cfg) }
            }
        case GHOSTTY_ACTION_CONFIG_CHANGE:
            guard let color = background(of: a.config_change.config) else { return false }
            onMain { view?.onBackground?(color) }
        default:
            return false
        }
        return true
    }
}

// Key, Korean composition and mouse handling are condensed from SurfaceView_AppKit.swift in Ghostty (MIT). See NOTICE.md.
import AppKit
import Carbon
import CryptoKit
import UniformTypeIdentifiers
import GhosttyKit

/// One terminal. The engine draws straight into this view's layer.
@MainActor
final class TerminalView: NSView, NSMenuItemValidation {
    private(set) var surface: ghostty_surface_t?

    var onTitle: ((String) -> Void)?
    /// The program ended.
    var onClose: (() -> Void)?
    /// A person wants to close it.
    var onAskClose: (() -> Void)?
    var onBackground: ((NSColor) -> Void)?
    var onPwd: ((String) -> Void)?
    var onNotify: ((String, String) -> Void)?
    enum Search { case start(String), end, total(Int), selected(Int) }
    var onSearch: ((Search) -> Void)?
    /// Total lines, first visible line, number of visible lines.
    var onScroll: ((Int, Int, Int) -> Void)?
    /// The address under the pointer while ⌘ is held, nil when it leaves. The text on screen may name another one (OSC 8).
    var onLink: ((String?) -> Void)?
    private(set) var pwd: String?

    /// What a program in this terminal last said it is doing (OSC 7501). Codex sends it as it works, waits for approval and finishes.
    struct Program: Equatable {
        enum State: Int { case idle, working, done, blocked, error }
        var state: State
        /// For blocked: 0 permission, 1 question, 2 auth. -1 if not said.
        var kind: Int
        var app: String
    }
    var program: Program? { didSet { if program != oldValue { onProgram?() } } }
    var onProgram: (() -> Void)?

    private let startDirectory: String
    private let environment: [String: String]
    /// Text to type once when the shell starts (Enter included).
    private let startInput: String?
    /// Device number of this terminal. Used to find which tab a running Claude is in.
    private(set) var tty: UInt32? { didSet { onTTY?() } }
    var onTTY: (() -> Void)?
    /// It became the first responder, by a click or otherwise.
    var onFocus: (() -> Void)?
    private var cursor: NSCursor = .iBeam
    private var focused = false
    private var markedText = ""
    /// Not nil while inside keyDown. Collects the text the input method commits and sends it at once.
    private var keyText: [String]?
    /// Command the input method handed back inside keyDown as "not mine". Needed so Enter, Tab or ⌃C that ended a composition is not lost.
    private var keyCommands: [Selector] = []
    private var lastPerformKeyEvent: TimeInterval?
    /// For testing: called in place of the input method. The real one does not attach while the app is in the background.
    var fakeInputMethod: (() -> Void)?
    private var windowObservers: [NSObjectProtocol] = []

    init(directory: String, environment: [String: String], startInput: String?) {
        startDirectory = FileManager.default.fileExists(atPath: directory) ? directory : NSHomeDirectory()
        self.environment = environment
        self.startInput = startInput
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        registerForDraggedTypes([.fileURL, .string])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    nonisolated static func from(_ userdata: UnsafeMutableRawPointer?) -> TerminalView? {
        userdata.map { Unmanaged<TerminalView>.fromOpaque($0).takeUnretainedValue() }
    }

    // MARK: Creating and closing

    private func createSurface() {
        guard surface == nil, let window, let app = GhosttyApp.shared.app else { return }
        var cfg = ghostty_surface_config_new()
        cfg.platform_tag = GHOSTTY_PLATFORM_MACOS
        cfg.platform = ghostty_platform_u(macos: ghostty_platform_macos_s(nsview: Unmanaged.passUnretained(self).toOpaque()))
        cfg.userdata = Unmanaged.passUnretained(self).toOpaque()
        cfg.scale_factor = window.backingScaleFactor

        let strings = environment.flatMap { [strdup($0.key)!, strdup($0.value)!] }
        defer { strings.forEach { free($0) } }
        var vars = stride(from: 0, to: strings.count, by: 2).map { ghostty_env_var_s(key: strings[$0], value: strings[$0 + 1]) }
        // The engine turns each byte of non-ASCII text in initial_input into a separate character (2026-12-16). Type such commands after it starts.
        let plain = startInput?.allSatisfy(\.isASCII) != false
        let input = plain ? startInput.map { strdup($0 + "\n")! } : nil
        defer { free(input) }
        startDirectory.withCString { dir in
            cfg.working_directory = dir
            if let input { cfg.initial_input = UnsafePointer(input) }
            vars.withUnsafeMutableBufferPointer { buf in
                cfg.env_vars = buf.baseAddress
                cfg.env_var_count = buf.count
                surface = ghostty_surface_new(app, &cfg)
            }
        }
        guard let surface else { NSLog("pipden: ghostty_surface_new failed"); return }
        syncColorScheme()
        syncSize()
        syncDisplay()
        ghostty_surface_set_focus(surface, focused)
        findTTY()
        if !plain, let startInput { type(startInput + "\n") }
    }

    /// The device appears after the shell starts. If it is not there yet, look again shortly.
    private func findTTY(tries: Int = 40) {
        guard let surface, tty == nil else { return }
        let s = ghostty_surface_tty_name(surface)
        defer { ghostty_string_free(s) }
        var st = stat()
        if let p = s.ptr, s.len > 0,
           stat(String(decoding: UnsafeRawBufferPointer(start: p, count: Int(s.len)), as: UTF8.self), &st) == 0 {
            tty = UInt32(bitPattern: st.st_rdev)
        } else if tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.findTTY(tries: tries - 1) }
        }
    }

    /// Shells without our integration (macOS's own bash, nu…) never report their folder, so look at the process.
    func pollDirectory() {
        guard pwd == nil, let surface else { return }
        let pid = ghostty_surface_foreground_pid(surface)
        if pid > 0, let dir = ClaudeWatch.directory(of: Int32(pid)) { onPwd?(dir) }
    }

    /// Name of the program in the foreground, nil if it is the shell at its prompt.
    var foreground: String? { foregroundGroup.flatMap(Processes.work) }

    /// The process group in front: the shell at its prompt, or the command line it runs.
    var foregroundGroup: pid_t? {
        guard let surface else { return nil }
        let pid = ghostty_surface_foreground_pid(surface)
        return pid > 0 ? pid_t(pid) : nil
    }

    private var tidied = Date.distantPast
    /// A program that was killed could not turn off what it had turned on: at the shell's prompt every move of the mouse would then be typed as numbers (2026-12-17).
    /// So switch those things off ourselves. Asked before each mouse event and key, and (`crashed`) when a Claude ended without cleaning up.
    /// True: this event must not go to the shell.
    @discardableResult
    func tidy(crashed: Bool = false) -> Bool {
        guard let surface, crashed || ghostty_surface_mouse_captured(surface) else { return false }
        let group = pid_t(ghostty_surface_foreground_pid(surface))
        guard group > 0, Processes.atPrompt(group) else { return false }
        guard tidied.timeIntervalSinceNow < -0.5 else { return true }   // on its way
        tidied = Date()
        let s = ghostty_surface_tty_name(surface)
        defer { ghostty_string_free(s) }
        guard let p = s.ptr, s.len > 0 else { return false }
        // Through the terminal device, so it arrives in order with what the shell prints.
        let fd = Darwin.open(String(decoding: UnsafeRawBufferPointer(start: p, count: Int(s.len)), as: UTF8.self), O_WRONLY | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        // Mouse reports, focus reports, special key codes, a hidden cursor, the full-screen page.
        let off = "\u{1B}[?9;1000;1002;1003;1004;1005;1006;1015;1016l\u{1B}[<9u\u{1B}[>4m\u{1B}[?25h\u{1B}[?1047l"
        _ = off.withCString { Darwin.write(fd, $0, strlen($0)) }
        // The prompt was printed on the page that just went away. A change of size makes the shell print it again.
        let size = ghostty_surface_size(surface)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, let s = self.surface, size.height_px > size.cell_height_px * 2 else { return }
            ghostty_surface_set_size(s, size.width_px, size.height_px - size.cell_height_px)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.syncSize() }
        }
        return true
    }

    /// Must be called before the view leaves the window. The engine holds this view's address.
    func close() {
        guard let s = surface else { return }
        surface = nil
        resize?.cancel()
        shrink?.cancel()
        syncSecureInput()
        ghostty_surface_free(s)
    }

    // MARK: Window, size, focus

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        guard let window else { return }
        let watch: [(Notification.Name, @MainActor (TerminalView) -> Void)] = [
            (NSWindow.didChangeScreenNotification, { $0.syncDisplay() }),
            (NSWindow.didBecomeKeyNotification, { $0.syncFocus() }),
            (NSWindow.didResignKeyNotification, { $0.syncFocus() }),
            (NSWindow.didChangeOcclusionStateNotification, { $0.syncVisible() }),
        ]
        for (name, run) in watch {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { run(self) } }
            })
        }
        createSurface()
        syncVisible()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resize?.cancel()
        guard isHiddenOrHasHiddenAncestor else { return syncSize() }
        // Resize hidden tabs once, after the window stops changing. Doing it all along makes twenty Claudes redraw every time.
        let work = DispatchWorkItem { [weak self] in self?.syncSize() }
        resize = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let surface, let window else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contentsScale = window.backingScaleFactor
        CATransaction.commit()
        ghostty_surface_set_content_scale(surface, window.backingScaleFactor, window.backingScaleFactor)
        syncSize()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncColorScheme()
    }

    private func syncSize() {
        guard let surface, window != nil else { return }
        let px = convertToBacking(bounds.size)
        guard px.width > 0, px.height > 0 else { return }
        ghostty_surface_set_size(surface, UInt32(px.width), UInt32(px.height))
    }

    private func syncDisplay() {
        guard let surface, let screen = window?.screen else { return }
        let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
        ghostty_surface_set_display_id(surface, id ?? 0)
    }

    private var resize: DispatchWorkItem?
    private var shrink: DispatchWorkItem?
    private var drawable = true, everShown = false

    /// Windows that cannot be seen are not drawn. A tab hidden for 10 seconds also gives back its graphics memory (text and programs stay; it is redrawn when shown).
    /// If it has never been shown, like tabs restored at launch, give it back at once: twenty of them added up to 1GB (2026-12-16).
    private func syncVisible() {
        guard let surface, let window else { return }
        shrink?.cancel()
        if isHiddenOrHasHiddenAncestor {
            let work = DispatchWorkItem { [weak self] in
                guard let self, let s = self.surface, isHiddenOrHasHiddenAncestor else { return }
                drawable = false
                _ = ghostty_surface_set_renderer_realized(s, false)
            }
            shrink = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (everShown ? 10 : 0.1), execute: work)
        } else {
            everShown = true
            if !drawable {
                drawable = true
                _ = ghostty_surface_set_renderer_realized(surface, true)
            }
        }
        ghostty_surface_set_occlusion(surface, window.occlusionState.contains(.visible) && !isHiddenOrHasHiddenAncestor)
    }

    override func viewDidHide() {
        super.viewDidHide()
        syncVisible()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        resize?.cancel()
        syncSize()
        syncVisible()
    }

    private func syncColorScheme() {
        guard let surface else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ghostty_surface_set_color_scheme(surface, dark ? GHOSTTY_COLOR_SCHEME_DARK : GHOSTTY_COLOR_SCHEME_LIGHT)
    }

    /// Keeps other apps from watching the keyboard while a password is asked for. On only while focused.
    private var secure = false
    private var secureOn = false
    func setSecureInput(_ on: Bool?) {
        secure = on ?? !secure
        syncSecureInput()
    }

    private func syncSecureInput() {
        let want = secure && focused && surface != nil
        guard want != secureOn else { return }
        secureOn = want
        _ = want ? EnableSecureEventInput() : DisableSecureEventInput()
    }

    private func syncFocus(first: Bool? = nil) {
        let now = (first ?? (window?.firstResponder === self)) && window?.isKeyWindow == true
        guard now != focused else { return }
        focused = now
        if !now { commitKorean() }
        if let surface { ghostty_surface_set_focus(surface, now) }
        syncSecureInput()
    }

    /// The Korean input method silently drops the syllable being composed when focus is lost. Commit it first (ghostty-org/ghostty#15137).
    private func commitKorean() {
        guard !markedText.isEmpty, InputSource.id?.contains("Korean") == true || InputSource.id?.contains("Gureum") == true else { return }
        let text = markedText
        markedText = ""
        syncPreedit()
        sendCommitted(text)
        inputContext?.discardMarkedText()
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { syncFocus(first: true); onFocus?() }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { syncFocus(first: false) }
        return ok
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityLabel() -> String? { L("Terminal") }
    override func accessibilityValue() -> Any? { readText() }
    override func accessibilitySelectedText() -> String? { selection() }

    // MARK: Reading and sending text

    func setPwd(_ p: String) {
        pwd = p
        onPwd?(p)
    }

    @discardableResult
    func perform(_ action: String) -> Bool {
        guard let surface else { return false }
        return ghostty_surface_binding_action(surface, action, UInt(action.utf8.count))
    }

    /// Inserts through the same path as paste (bracketed paste).
    func pasteText(_ text: String) {
        guard let surface, !text.isEmpty else { return }
        ghostty_surface_text(surface, text, UInt(text.utf8.count))
    }

    /// The visible screen, or everything including scrollback.
    func readText(scrollback: Bool = false) -> String {
        guard let surface else { return "" }
        let tag = scrollback ? GHOSTTY_POINT_SCREEN : GHOSTTY_POINT_VIEWPORT
        let sel = ghostty_selection_s(
            top_left: ghostty_point_s(tag: tag, coord: GHOSTTY_POINT_COORD_TOP_LEFT, x: 0, y: 0),
            bottom_right: ghostty_point_s(tag: tag, coord: GHOSTTY_POINT_COORD_BOTTOM_RIGHT, x: 0, y: 0),
            rectangle: false)
        var t = ghostty_text_s()
        guard ghostty_surface_read_text(surface, sel, &t) else { return "" }
        defer { ghostty_surface_free_text(surface, &t) }
        return Self.string(t)
    }

    func selection() -> String? {
        guard let surface else { return nil }
        var t = ghostty_text_s()
        guard ghostty_surface_read_selection(surface, &t) else { return nil }
        defer { ghostty_surface_free_text(surface, &t) }
        return Self.string(t)
    }

    private static func string(_ t: ghostty_text_s) -> String {
        guard let p = t.text else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: p, count: Int(t.text_len)), as: UTF8.self)
    }

    // MARK: Clipboard

    /// text: nil when there is no plain text to give. available: the forms the clipboard holds, for a program that asked for the list.
    func completeClipboard(_ text: String?, available: [String], state: UInt, confirmed: Bool) {
        guard let surface, let request = UnsafeMutableRawPointer(bitPattern: state) else { return }
        guard let mime = strdup("text/plain"), let data = strdup(text ?? "") else { return }
        let names = available.compactMap { strdup($0) }
        defer { free(mime); free(data); names.forEach { free($0) } }
        var item = ghostty_clipboard_content_s(mime: mime, data: data, len: strlen(data))
        let list = names.map { UnsafePointer($0) }
        withUnsafePointer(to: &item) { one in
            list.withUnsafeBufferPointer { l in
                var done = ghostty_clipboard_complete_s(contents: text == nil ? nil : one, contents_len: text == nil ? 0 : 1, available: l.baseAddress, available_len: l.count, confirmed: confirmed, remember: false)
                ghostty_surface_complete_clipboard_request(surface, &done, request)
            }
        }
    }

    /// Always answer, whether allowed or denied, or the engine's request is never released.
    func confirmClipboardRead(_ text: String?, available: [String], state: UInt, isPaste: Bool) {
        let shown = text ?? available.joined(separator: "\n")
        ask(isPaste ? L("Pasting several lines may run them right away") : L("A program wants to read the clipboard"), shown, byUser: isPaste) { [weak self] ok in
            guard let self, let surface, let request = UnsafeMutableRawPointer(bitPattern: state) else { return }
            if ok { completeClipboard(text, available: available, state: state, confirmed: true) } else { ghostty_surface_deny_clipboard_request(surface, request) }
        }
    }

    func confirmClipboardWrite(_ text: String) {
        ask(L("A program wants to change the clipboard"), text) { if $0 { Clipboard.write(text) } }
    }

    /// byUser: the user just asked for it, so Return means yes. A program's request can appear while the user is typing, so there Return must do nothing.
    private func ask(_ title: String, _ body: String, byUser: Bool = false, allow: String = L("Allow"), done: @escaping (Bool) -> Void) {
        guard let window else { return done(false) }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = String(body.prefix(600)) + (body.count > 600 ? "\n" + L("… and \(body.count - 600) more characters") : "")
        alert.addButton(withTitle: allow)
        alert.buttons[0].keyEquivalent = byUser ? "\r" : ""
        alert.addButton(withTitle: L("Cancel"))
        alert.window.preventsApplicationTerminationWhenModal = false
        alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn) }
    }

    @objc func copy(_ sender: Any?) { perform("copy_to_clipboard") }
    @objc func paste(_ sender: Any?) { perform("paste_from_clipboard") }
    @objc override func selectAll(_ sender: Any?) { perform("select_all") }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(copy(_:)) { return surface.map { ghostty_surface_has_selection($0) } ?? false }
        return true
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { drop(sender.draggingPasteboard) }

    func drop(_ board: NSPasteboard) -> Bool {
        guard let text = Clipboard.read(board) else { return false }
        // Dropped text skips the engine's own check for several lines.
        if text.contains(where: \.isNewline) {
            ask(L("Pasting several lines may run them right away"), text, byUser: true) { [weak self] in if $0 { self?.pasteText(text) } }
        } else {
            pasteText(text)
        }
        return true
    }

    // MARK: Links

    /// Web addresses open in the default browser, file paths in the default app, or in Finder with ⌥. Relative paths start from the current folder.
    func openLink(_ raw: String) {
        linkOpened = true
        guard let url = target(raw, rows: clickRows) else { return NSSound.beep() }
        if url.isFileURL {
            inFinder || Self.runs(url) ? Self.reveal(url) : Self.open(url)
        } else if ["http", "https", "mailto"].contains(url.scheme?.lowercased()) {
            Self.open(url)
        } else {
            // Any other app's address. The text on screen may say something else, so show where it goes.
            ask(L("Open this address in another app?"), url.absoluteString, allow: L("Open")) { if $0 { Self.open(url) } }
        }
    }
    /// Replaced in tests, so nothing opens on the screen.
    static var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    static var reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    /// Opening this file would run it: apps, installers, and whatever opens in a terminal. Files cloned with git carry no quarantine mark, so macOS would not warn. Show them in Finder instead.
    static func runs(_ url: URL) -> Bool {
        let file = url.resolvingSymlinksInPath()
        if ["app", "command", "tool", "terminal", "pkg", "mpkg", "workflow", "action", "jar", "webloc", "inetloc", "fileloc"].contains(file.pathExtension.lowercased()) { return true }
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: file), let bundle = Bundle(url: app), let id = bundle.bundleIdentifier else { return false }
        // Terminals say so in their Info.plist (the role "Shell"). The rest by name.
        let types = bundle.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        return types.contains { $0["CFBundleTypeRole"] as? String == "Shell" } || id == Bundle.main.bundleIdentifier
            || ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "com.github.wez.wezterm", "dev.warp.", "org.alacritty", "io.alacritty", "co.zeit.hyper", "org.tabby",
                "com.raphaelamorim.rio", "com.cmuxterm.", "org.python.PythonLauncher", "com.apple.ScriptEditor2", "com.apple.Automator", "com.apple.automator"].contains(where: id.hasPrefix)
    }

    /// What a link found by the engine opens. A path broken over two lines counts whole (see `wrapped`).
    /// `rows`: the screen, read before the engine got the click. The engine calls `openLink` holding the screen lock, so reading it there would hang.
    private func target(_ raw: String, rows: [String]?) -> URL? {
        let base = pwd ?? startDirectory
        if let surface, let rows {
            let columns = Int(ghostty_surface_size(surface).columns)
            if let url = Self.wrapped(raw, rows: rows, columns: columns).lazy.compactMap({ Self.linkTarget($0, base: base) }).first(where: \.isFileURL) { return url }
        }
        return Self.linkTarget(raw, base: base)
    }

    /// Claude Code breaks a long path with a real line break, so the engine finds one piece of it. This gives the piece
    /// joined with the line it goes on to, or comes from, longest first. Only a line that reaches the right edge is joined.
    static func wrapped(_ raw: String, rows: [String], columns: Int) -> [String] {
        guard !raw.isEmpty, raw.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) == nil else { return [] }
        func width(_ s: Substring) -> Int {
            s.unicodeScalars.reduce(0) { n, c in
                let wide = [0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0x1F300...0x1FAFF].contains { $0.contains(Int(c.value)) }
                return n + (wide ? 2 : 1)
            }
        }
        let lines = rows.map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
        func full(_ i: Int) -> Bool { width(lines[i][...]) >= columns - 12 }
        var out: [String] = []
        for (i, line) in lines.enumerated() {
            // The piece ends a full line: add words from the start of the next line.
            if line.hasSuffix(raw), full(i), i + 1 < lines.count {
                let words = lines[i + 1].trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
                for n in stride(from: words.count, through: 1, by: -1) {
                    let more = words.prefix(n).joined(separator: " ")
                    out += [raw + more, raw + " " + more]
                }
            }
            // The piece starts a line after a full one: add the end of that line, from where a path starts there.
            if line.trimmingCharacters(in: .whitespaces).hasPrefix(raw), i > 0, full(i - 1) {
                let prev = lines[i - 1]
                for at in prev.indices where "/~".contains(prev[at]) && (at == prev.startIndex || " (\"'`".contains(prev[prev.index(before: at)])) {
                    out += [String(prev[at...]) + raw, String(prev[at...]) + " " + raw]
                }
            }
        }
        return out
    }

    /// Slack writes links as <address|text>. Claude Code marks "address|te" up to the first space as one link (2.1.350), which is the wrong address. A "|" is not allowed in an address, but some sites use it after the "?".
    static func withoutLabel(_ link: String) -> String {
        link.replacingOccurrences(of: "^([A-Za-z][A-Za-z0-9+.-]*://[^?|]*)\\|.*$", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "^([A-Za-z][A-Za-z0-9+.-]*://[^|]*)\\|[ -~]*[^ -~].*$", with: "$1", options: .regularExpression)
    }

    /// Decides what to open from the clicked text. "a.swift:12" is a file (not an address like a.swift), and Korean stuck to the end ("a.png이고") is removed. nil if there is no such file.
    static func linkTarget(_ raw: String, base: String) -> URL? {
        var raw = withoutLabel(raw)
        // "https://…" is always an address. A folder named "https:" must not turn it into a file.
        let isAddress = raw.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
        // Claude Code links everything up to a space or comma: "https://…/q"라고, "https://…/x…". An address cannot hold
        // these characters (RFC 3986 leaves them out), so the address ends at the first one.
        if isAddress, let cut = raw.firstIndex(where: { "\"<>`{}\\^…。、，」』）】".contains($0) }) { raw = String(raw[..<cut]) }
        let particles = "(으로는|에서는|에서도|에는|까지는|부터는|이라고|이라는|라고|라는|처럼|보다|으로|에서|까지|부터|이에요|예요|입니다|이고|이며|이라|이나|인데|하고|을|를|이|가|은|는|에|의|로|와|과|도|만)"
        // Files: cut the Korean at the end one letter at a time until a file is there. A list of endings is never complete ("이고" was missing, 2026-12-16).
        var tries = [raw]
        while let s = tries.last, let c = s.last, "가"..."힣" ~= c || " ,.".contains(c), tries.count < 40 { tries.append(String(s.dropLast())) }
        // Addresses cannot be checked, so only known endings go, and only right after a letter that is not Korean.
        // Claude Code links "(https://…/X-1)와," up to the comma, so a ")" with no "(" in the address goes too.
        var trimmed = raw
        while true {
            var s = trimmed.replacingOccurrences(of: "(?<=[!-~])\(particles)$", with: "", options: .regularExpression)
                .replacingOccurrences(of: "[.,;:!?'\"]+$", with: "", options: .regularExpression)
            for (open, close) in [("(", ")"), ("[", "]")] where s.hasSuffix(close) && s.components(separatedBy: close).count > s.components(separatedBy: open).count { s.removeLast() }
            if s == trimmed { break }
            trimmed = s
        }
        // A folder is what is left of "src/ is here" or of "src/" with a particle, but not of a missing file in it.
        func ends(_ s: String) -> Bool { raw.dropFirst(s.count).range(of: "^($| |\(particles)([ ,.]|$))", options: .regularExpression) != nil }
        for s in tries where !isAddress && !s.isEmpty && (!s.hasSuffix("/") || ends(s)) {
            for p in [s, s.replacingOccurrences(of: ":[0-9]+([:-][0-9]+)?$", with: "", options: .regularExpression)] {
                let file = URL(fileURLWithPath: (p as NSString).expandingTildeInPath, relativeTo: URL(fileURLWithPath: base, isDirectory: true))
                if FileManager.default.fileExists(atPath: file.path) { return file }
            }
        }
        if isAddress, let url = URL(string: trimmed), url.isFileURL { return ["", "localhost"].contains(url.host ?? "") && FileManager.default.fileExists(atPath: url.path) ? url.standardizedFileURL : nil }
        guard let url = URL(string: trimmed), let scheme = url.scheme, trimmed.dropFirst(scheme.count + 1).contains(where: { !$0.isNumber }) else { return nil }
        return url
    }

    /// The file or folder at a point: the link there, or else the selected text (the engine selects the word under a right-click).
    private func file(at e: NSEvent) -> URL? {
        guard let surface, !tidy() else { return nil }
        // The engine looks for links only while ⌘ is down, and answers within the call.
        let p = convert(e.locationInWindow, from: nil), tell = onLink
        var found: String?
        onLink = { if let s = $0, !s.isEmpty { found = s } }
        ghostty_surface_mouse_pos(surface, -1, -1, GHOSTTY_MODS_SUPER)   // it does not look twice at the same cell
        ghostty_surface_mouse_pos(surface, p.x, bounds.height - p.y, GHOSTTY_MODS_SUPER)
        ghostty_surface_mouse_pos(surface, p.x, bounds.height - p.y, Mods.toGhostty(e.modifierFlags))
        onLink = tell
        let text = found ?? selection()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, !text.contains(where: \.isNewline), let url = found != nil ? target(text, rows: readText().components(separatedBy: "\n")) : Self.linkTarget(text, base: pwd ?? startDirectory), url.isFileURL else { return nil }
        return url
    }

    // MARK: Pictures

    /// The kitty graphics picture under the mouse, saved as a PNG so other apps can open it. nil if there is none.
    func pictureFile() -> URL? {
        guard let surface else { return nil }
        var img = ghostty_image_s()
        guard ghostty_surface_image_at_mouse(surface, &img) else { return nil }
        defer { ghostty_surface_free_image(surface, &img) }
        guard let p = img.data else { return nil }
        return Self.savePNG(Data(bytes: p, count: Int(img.len)), width: Int(img.width), height: Int(img.height), channels: Int(img.channels))
    }

    /// Pictures stay for a day in the app's cache folder. The same picture keeps its name.
    static func savePNG(_ data: Data, width: Int, height: Int, channels: Int) -> URL? {
        guard (1...4).contains(channels), width > 0, height > 0, data.count == width * height * channels,
              let space = channels <= 2 ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8 * channels, bytesPerRow: width * channels, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: (channels % 2 == 0 ? CGImageAlphaInfo.last : .none).rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let fm = FileManager.default
        let folder = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pipden/Pictures", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for old in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where ((try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) < Date(timeIntervalSinceNow: -86400) {
            try? fm.removeItem(at: old)
        }
        let name = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        let url = folder.appendingPathComponent("picture-\(name).png")
        if fm.fileExists(atPath: url.path) { return url }
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out) ? url : nil
    }

    @objc private func showInFinder(_ item: NSMenuItem) { (item.representedObject as? URL).map(Self.reveal) }

    // MARK: Mouse

    /// ⌥ was down at the last click: show the file in Finder.
    private var inFinder = false

    /// The engine knows a link only by ⌘ alone, so ⌘⌥ is ⌘ to it.
    private func mods(_ e: NSEvent) -> ghostty_input_mods_e {
        let f = e.modifierFlags
        return Mods.toGhostty(f.isSuperset(of: [.command, .option]) ? f.subtracting(.option) : f)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeAlways], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    func setCursor(_ shape: ghostty_action_mouse_shape_e) {
        switch shape {
        case GHOSTTY_MOUSE_SHAPE_DEFAULT: cursor = .arrow
        case GHOSTTY_MOUSE_SHAPE_TEXT: cursor = .iBeam
        case GHOSTTY_MOUSE_SHAPE_POINTER: cursor = .pointingHand
        case GHOSTTY_MOUSE_SHAPE_CROSSHAIR: cursor = .crosshair
        case GHOSTTY_MOUSE_SHAPE_GRAB: cursor = .openHand
        case GHOSTTY_MOUSE_SHAPE_GRABBING: cursor = .closedHand
        case GHOSTTY_MOUSE_SHAPE_NOT_ALLOWED: cursor = .operationNotAllowed
        default: return
        }
        window?.invalidateCursorRects(for: self)
    }

    @discardableResult
    private func button(_ e: NSEvent, _ state: ghostty_input_mouse_state_e, _ b: ghostty_input_mouse_button_e) -> Bool {
        guard let surface, !tidy() else { return false }
        inFinder = e.modifierFlags.contains(.option)
        return ghostty_surface_mouse_button(surface, state, b, mods(e))
    }

    private func move(_ e: NSEvent) {
        guard let surface, !tidy() else { return }
        let p = convert(e.locationInWindow, from: nil)
        ghostty_surface_mouse_pos(surface, p.x, bounds.height - p.y, mods(e))
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        move(e)
        (pressedAt, linkOpened) = (e.locationInWindow, false)
        clickRows = e.modifierFlags.contains(.command) ? readText().components(separatedBy: "\n") : nil
        button(e, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT)
    }
    override func mouseUp(with e: NSEvent) {
        defer { clickRows = nil }
        button(e, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT)
        // ⌘-click on a picture (Claude Code's thumbnails) opens it in the default app, or in Finder with ⌥. A drag is a selection.
        guard e.modifierFlags.contains(.command), !linkOpened, let p = pressedAt, hypot(p.x - e.locationInWindow.x, p.y - e.locationInWindow.y) < 4,
              let file = pictureFile() else { return }
        inFinder ? Self.reveal(file) : Self.open(file)
    }
    private var pressedAt: NSPoint?, linkOpened = false, clickRows: [String]?
    override func rightMouseDown(with e: NSEvent) {
        if !button(e, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_RIGHT) { super.rightMouseDown(with: e) }
    }
    override func rightMouseUp(with e: NSEvent) {
        if !button(e, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_RIGHT) { super.rightMouseUp(with: e) }
    }
    override func otherMouseDown(with e: NSEvent) { if e.buttonNumber == 2 { button(e, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_MIDDLE) } }
    override func otherMouseUp(with e: NSEvent) { if e.buttonNumber == 2 { button(e, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_MIDDLE) } }
    override func mouseMoved(with e: NSEvent) { move(e) }
    override func mouseDragged(with e: NSEvent) { move(e) }
    override func rightMouseDragged(with e: NSEvent) { move(e) }
    override func otherMouseDragged(with e: NSEvent) { move(e) }
    override func mouseEntered(with e: NSEvent) { move(e) }
    override func mouseExited(with e: NSEvent) {
        guard let surface, NSEvent.pressedMouseButtons == 0, !tidy() else { return }
        ghostty_surface_mouse_pos(surface, -1, -1, Mods.toGhostty(e.modifierFlags))
    }

    override func scrollWheel(with e: NSEvent) {
        guard let surface, !tidy() else { return }
        let precise = e.hasPreciseScrollingDeltas
        let k = precise ? 2.0 : 1.0
        let momentum: ghostty_input_mouse_momentum_e
        switch e.momentumPhase {
        case .began: momentum = GHOSTTY_MOUSE_MOMENTUM_BEGAN
        case .stationary: momentum = GHOSTTY_MOUSE_MOMENTUM_STATIONARY
        case .changed: momentum = GHOSTTY_MOUSE_MOMENTUM_CHANGED
        case .ended: momentum = GHOSTTY_MOUSE_MOMENTUM_ENDED
        case .cancelled: momentum = GHOSTTY_MOUSE_MOMENTUM_CANCELLED
        case .mayBegin: momentum = GHOSTTY_MOUSE_MOMENTUM_MAY_BEGIN
        default: momentum = GHOSTTY_MOUSE_MOMENTUM_NONE
        }
        let mods = Int32(precise ? 1 : 0) | Int32(momentum.rawValue) << 1
        ghostty_surface_mouse_scroll(surface, e.scrollingDeltaX * k, e.scrollingDeltaY * k, mods)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: L("Copy"), action: #selector(copy(_:)), keyEquivalent: "")
        m.addItem(withTitle: L("Paste"), action: #selector(paste(_:)), keyEquivalent: "")
        if let url = file(at: event) {
            m.addItem(.separator())
            let item = m.addItem(withTitle: L("Show in Finder"), action: #selector(showInFinder(_:)), keyEquivalent: "")
            (item.target, item.representedObject) = (self, url)
        }
        return m
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        guard let surface else { return interpretKeyEvents([event]) }
        tidy()

        // Apply modifiers changed by the config, such as macos-option-as-alt.
        let want = Mods.fromGhostty(ghostty_surface_key_translation_mods(surface, Mods.toGhostty(event.modifierFlags)))
        var mods = event.modifierFlags
        for f in [NSEvent.ModifierFlags.shift, .control, .option, .command] {
            if want.contains(f) { mods.insert(f) } else { mods.remove(f) }
        }
        // If nothing changed, the original event object must be used as is. A new one breaks Korean input.
        let translated = mods == event.modifierFlags ? event : NSEvent.keyEvent(
            with: event.type, location: event.locationInWindow, modifierFlags: mods,
            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
            characters: event.characters(byApplyingModifiers: mods) ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            isARepeat: event.isARepeat, keyCode: event.keyCode) ?? event

        let action = event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS

        // With ⌥ as Meta, ⌥B turns into a Korean vowel while the Korean input method is on. Send the Latin letter without going through the input method.
        if event.modifierFlags.contains(.option), !mods.contains(.option),
           let c = USKeys.character[UInt32(event.keyCode)], !markedText.isEmpty || translated.characters?.unicodeScalars.first.map({ $0.value > 0x7F }) == true {
            commitKorean()
            var k = event.ghosttyKey(action, translationMods: mods)
            k.unshifted_codepoint = c.unicodeScalars.first!.value
            (mods.contains(.shift) ? String(c).uppercased() : String(c)).withCString { p in
                k.text = p
                _ = ghostty_surface_key(surface, k)
            }
            return
        }
        let markedBefore = markedText
        let hadMarked = !markedBefore.isEmpty
        let sourceBefore = InputSource.id

        keyText = []
        keyCommands = []
        defer { keyText = nil }
        lastPerformKeyEvent = nil
        if let fakeInputMethod { fakeInputMethod() } else { interpretKeyEvents([translated]) }

        // If it was the input source switch key, do not send it to the terminal.
        let sourceChanged = sourceBefore != InputSource.id
        if !hadMarked, sourceChanged { return }

        syncPreedit(clear: hadMarked)
        let composing = !markedText.isEmpty || hadMarked
        let texts = keyText ?? []

        // The syllable being composed was committed: send the text first, then the key if the input method handed it back.
        // (Enter while composing → insertText(…) + insertNewline:.) Follows ghostty-org/ghostty#15048.
        if hadMarked, !texts.isEmpty {
            let handedBack = !keyCommands.isEmpty && markedText.isEmpty && !sourceChanged
            // The last letter of the composition was deleted: the terminal never received it, so send nothing.
            if handedBack, keyCommands.contains(#selector(deleteBackward(_:))), texts.joined() == markedBefore { return }
            for t in texts where !(composing && Self.isControl(t)) { sendCommitted(t, action) }
            if handedBack { sendKey(action, event, translated) }
            return
        }
        if !texts.isEmpty {
            for t in texts where !(composing && Self.isControl(t)) { sendKey(action, event, translated, text: t) }
            return
        }
        if composing, Self.isControl(event.characters) { return }
        sendKey(action, event, translated, text: translated.ghosttyText, composing: composing)
    }

    override func keyUp(with event: NSEvent) { sendKey(GHOSTTY_ACTION_RELEASE, event) }

    override func flagsChanged(with event: NSEvent) {
        let mod: UInt32, right: Int32?
        switch event.keyCode {
        case 0x39: (mod, right) = (GHOSTTY_MODS_CAPS.rawValue, nil)
        case 0x38: (mod, right) = (GHOSTTY_MODS_SHIFT.rawValue, nil)
        case 0x3C: (mod, right) = (GHOSTTY_MODS_SHIFT.rawValue, NX_DEVICERSHIFTKEYMASK)
        case 0x3B: (mod, right) = (GHOSTTY_MODS_CTRL.rawValue, nil)
        case 0x3E: (mod, right) = (GHOSTTY_MODS_CTRL.rawValue, NX_DEVICERCTLKEYMASK)
        case 0x3A: (mod, right) = (GHOSTTY_MODS_ALT.rawValue, nil)
        case 0x3D: (mod, right) = (GHOSTTY_MODS_ALT.rawValue, NX_DEVICERALTKEYMASK)
        case 0x37: (mod, right) = (GHOSTTY_MODS_SUPER.rawValue, nil)
        case 0x36: (mod, right) = (GHOSTTY_MODS_SUPER.rawValue, NX_DEVICERCMDKEYMASK)
        default: return
        }
        if hasMarkedText() { return }
        let held = Mods.toGhostty(event.modifierFlags).rawValue & mod != 0
        let side = right.map { event.modifierFlags.rawValue & UInt($0) != 0 } ?? true
        let pressed = held && side
        // ⌘⌥ is ⌘ to the engine here too (see mods), or a link under a resting mouse is not found.
        if pressed, mod == GHOSTTY_MODS_ALT.rawValue, event.modifierFlags.contains(.command) { return }
        guard let surface else { return }
        var k = event.ghosttyKey(pressed ? GHOSTTY_ACTION_PRESS : GHOSTTY_ACTION_RELEASE)
        k.mods = mods(event)
        _ = ghostty_surface_key(surface, k)
    }

    /// AppKit offers ⌘ and ⌃ combinations here first. Engine shortcuts go to the engine, the rest to the menu first.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self, let surface else { return false }
        // App menu items (new tab, close, ⌘1–9…) win over the engine's default shortcuts. Only copy and paste go to the engine.
        if let item = ActionItem.find(event) {
            if !event.isARepeat || event.keyCode == 48 { item.trigger() }
            return true
        }
        let edit = event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command && ["a", "c", "v"].contains(event.shortcut)
        if !edit, NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        var key = event.ghosttyKey(GHOSTTY_ACTION_PRESS)
        var flags = ghostty_binding_flags_e(0)
        let bound = (event.characters ?? "").withCString { p in
            key.text = p
            return ghostty_surface_key_is_binding(surface, key, &flags)
        }
        if bound {
            // While a syllable is being composed, commit it and send the key past the input method. Otherwise that uses the key up and ⌘V pastes nothing.
            if event.modifierFlags.contains(.command), hasMarkedText() {
                commitKorean()
                if !hasMarkedText() {
                    sendKey(event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS, event, text: event.characters)
                    return true
                }
            }
            keyDown(with: event)
            return true
        }

        let chars: String
        switch event.charactersIgnoringModifiers {
        case "\r":
            guard event.modifierFlags.contains(.control) else { return false }
            chars = "\r"
        case "/":
            // Left alone, ⌃/ makes macOS beep.
            guard event.modifierFlags.contains(.control), event.modifierFlags.isDisjoint(with: [.shift, .command, .option]) else { return false }
            chars = "_"
        default:
            if event.timestamp == 0 { return false }
            guard !event.modifierFlags.isDisjoint(with: [.command, .control]) else {
                lastPerformKeyEvent = nil
                return false
            }
            // The first time, pass it to the system; if doCommand sends the same event back, send it to the terminal.
            guard let last = lastPerformKeyEvent, last == event.timestamp else {
                lastPerformKeyEvent = event.timestamp
                return false
            }
            lastPerformKeyEvent = nil
            chars = event.characters ?? ""
        }
        guard let e = NSEvent.keyEvent(
            with: .keyDown, location: event.locationInWindow, modifierFlags: event.modifierFlags,
            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
            characters: chars, charactersIgnoringModifiers: chars,
            isARepeat: event.isARepeat, keyCode: event.keyCode) else { return false }
        keyDown(with: e)
        return true
    }

    @discardableResult
    private func sendKey(_ action: ghostty_input_action_e, _ event: NSEvent, _ translated: NSEvent? = nil,
                         text: String? = nil, composing: Bool = false) -> Bool {
        guard let surface else { return false }
        var k = event.ghosttyKey(action, translationMods: translated?.modifierFlags)
        k.composing = composing
        guard let text, let first = text.utf8.first, first >= 0x20 else { return ghostty_surface_key(surface, k) }
        return text.withCString { p in
            k.text = p
            return ghostty_surface_key(surface, k)
        }
    }

    /// Presses one key on behalf of a command.
    func press(keyCode: UInt32, mods: ghostty_input_mods_e, character: Character?) {
        guard let surface else { return }
        var k = ghostty_input_key_s()
        k.keycode = keyCode
        k.mods = mods
        k.unshifted_codepoint = character?.unicodeScalars.first?.value ?? 0
        for action in [GHOSTTY_ACTION_PRESS, GHOSTTY_ACTION_RELEASE] {
            k.action = action
            _ = ghostty_surface_key(surface, k)
        }
    }

    /// Types text on behalf of a command. Line breaks are pressed as Enter.
    func type(_ text: String) {
        guard let surface else { return }
        var first = true
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            if !first { press(keyCode: 36, mods: GHOSTTY_MODS_NONE, character: "\r") }
            first = false
            let s = String(line)
            if !s.isEmpty { ghostty_surface_text_input(surface, s, UInt(s.utf8.count)) }
        }
    }

    /// Text committed by the input method. Sends only the text, whatever key was pressed.
    private func sendCommitted(_ text: String, _ action: ghostty_input_action_e = GHOSTTY_ACTION_PRESS) {
        guard let surface else { return }
        var k = ghostty_input_key_s()
        k.action = action
        text.withCString { p in
            k.text = p
            _ = ghostty_surface_key(surface, k)
        }
    }

    private static func isControl(_ text: String?) -> Bool {
        guard let s = text?.unicodeScalars, s.count == 1 else { return false }
        return s.first!.value < 0x20
    }

    private func syncPreedit(clear: Bool = true) {
        guard let surface else { return }
        if !markedText.isEmpty {
            ghostty_surface_preedit(surface, markedText, UInt(markedText.utf8.count))
        } else if clear {
            ghostty_surface_preedit(surface, nil, 0)
        }
    }
}

// MARK: - Korean input method

extension TerminalView: @preconcurrency NSTextInputClient {
    private static func plain(_ any: Any) -> String {
        (any as? NSAttributedString)?.string ?? (any as? String) ?? ""
    }

    func hasMarkedText() -> Bool { !markedText.isEmpty }

    func markedRange() -> NSRange {
        markedText.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: markedText.utf16.count)
    }

    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedText = Self.plain(string)
        if keyText == nil { syncPreedit() }
    }

    func unmarkText() {
        guard !markedText.isEmpty else { return }
        markedText = ""
        syncPreedit()
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = Self.plain(string)
        let had = hasMarkedText()
        unmarkText()
        if keyText != nil {
            keyText?.append(text)
        } else if had, !text.isEmpty {
            sendCommitted(text)
        } else if let surface, !text.isEmpty {
            ghostty_surface_text_input(surface, text, UInt(text.utf8.count))
        }
    }

    /// Without this, every unused command beeps. ⌘ combinations the system did not use come back to the terminal here.
    override func doCommand(by selector: Selector) {
        if keyText != nil {
            keyCommands.append(selector)
            return
        }
        if let last = lastPerformKeyEvent, let now = NSApp.currentEvent, last == now.timestamp { NSApp.sendEvent(now) }
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point: NSPoint) -> Int { 0 }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let surface, let window else { return .zero }
        var x = 0.0, y = 0.0, w = 0.0, h = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &w, &h)
        let r = NSRect(x: x, y: bounds.height - y, width: range.length == 0 ? 0 : w, height: h)
        return window.convertToScreen(convert(r, to: nil))
    }
}

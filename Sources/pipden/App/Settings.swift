import AppKit
import ServiceManagement

/// Settings window (⌘,). Choices apply immediately.
@MainActor
final class Settings: NSObject, NSWindowDelegate {
    private let state: AppState
    private(set) var window: NSWindow?
    private let look = NSSegmentedControl(labels: [L("System"), L("Light"), L("Dark")], trackingMode: .selectOne, target: nil, action: nil)
    private let light = NSPopUpButton(), dark = NSPopUpButton(), chara = NSPopUpButton(), icons = NSPopUpButton()
    static let outside = L("Let programs outside pipden control it (scripts, tmux, background jobs)")
    private var switches: [(box: NSButton, isOn: () -> Bool, set: (Bool) -> Void)] = []

    init(state: AppState) { self.state = state }

    func show() {
        let w = window ?? build()
        fillChara()
        refresh()
        // A test run never takes the screen or the focus.
        if Env.isTest { w.orderBack(nil) } else { w.makeKeyAndOrderFront(nil) }
    }

    /// Closes the settings window if it is the one in use. ⌘W must not close the tab behind it.
    func closeIfKey() -> Bool {
        guard let window, window.isKeyWindow else { return false }
        window.close()
        return true
    }

    private func build() -> NSWindow {
        look.target = self
        look.action = #selector(setLook)
        icons.addItems(withTitles: [L("Claude and Codex logos (default)"), L("Dot Buddy icons")])
        for p in [light, dark, chara, icons] {
            p.target = self
            p.action = p === chara ? #selector(setChara) : p === icons ? #selector(setIcons) : #selector(setTheme)
            p.widthAnchor.constraint(equalToConstant: 280).isActive = true
        }
        let all = Theme.all()
        fill(light, all.filter { !$0.isDark }, Theme.standard.light)
        fill(dark, all.filter(\.isDark), Theme.standard.dark)

        let state = state
        func box(_ title: String, _ isOn: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> NSButton {
            let b = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggle))
            switches.append((b, isOn, set))
            return b
        }
        let boxes = [
            box(L("Ask before quitting"), { state.confirmQuit }, { state.confirmQuit = $0 }),
            box(L("Ask before closing (always asks while something is working)"), { state.confirmClose }, { state.confirmClose = $0 }),
            box(L("Show content in notifications (off: session name only)"), { state.notifyBody }, { state.notifyBody = $0 }),
            box(L("Resume Claude and Codex conversations when pipden opens"), { state.resumeClaude }, { state.resumeClaude = $0 }),
            box(L("Show Claude usage in the sidebar"), { state.usageClaude }, { state.usageClaude = $0 }),
            box(L("Show Codex usage in the sidebar"), { state.usageCodex }, { state.usageCodex = $0 }),
            box(Self.outside, { state.allowOutside }, { state.allowOutside = $0 }),
            box(L("Open at login"), { LoginItem.isOn }, { LoginItem.set($0) }),
        ] + (Release.isOurs ? [box(L("Update automatically (while everything is idle and you are away)"), { state.autoUpdate == true }, { state.autoUpdate = $0 })] : [])
        let file = NSButton(title: L("Open Config File…"), target: self, action: #selector(openFile))
        func name(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }
        let grid = NSGridView(views: [
            [name(L("Appearance")), look], [name(L("Terminal theme, light")), light], [name(L("Terminal theme, dark")), dark], [name(L("Character")), chara], [name(L("Tab icons")), icons],
        ] + boxes.enumerated().map { i, b in [i == 0 ? name(L("Behavior")) : NSGridCell.emptyContentView, b] } + [[name(L("Font and shortcuts")), file]])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.row(at: 5).topPadding = 10
        grid.row(at: grid.numberOfRows - 1).topPadding = 10
        grid.translatesAutoresizingMaskIntoConstraints = false

        let w = SettingsWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("Settings")
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        let v = NSView()
        v.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: v.topAnchor, constant: 20), grid.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -20),
            grid.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 24), grid.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -24),
        ])
        w.contentView = v
        w.setContentSize(v.fittingSize)
        w.center()
        window = w
        return w
    }

    private func fill(_ p: NSPopUpButton, _ themes: [Theme], _ standard: String) {
        let m = NSMenu()
        func add(_ t: Theme, _ title: String) {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            i.representedObject = t.name
            i.image = t.swatch
            m.addItem(i)
        }
        if let t = themes.first(where: { $0.name == standard }) {
            add(t, L("\(t.name) (default)"))
            m.addItem(.separator())
        }
        themes.filter { $0.name != standard }.forEach { add($0, $0.name) }
        p.menu = m
    }

    private func fillChara() {
        let m = NSMenu()
        func add(_ title: String, _ id: String?) {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            i.representedObject = id
            m.addItem(i)
        }
        add(L("Same as Dot Buddy (\(Chara.pick(nil).name))"), nil)
        m.addItem(.separator())
        add("Pip", Chara.pipID)
        Chara.packs().forEach { add($0.name, $0.id) }
        chara.menu = m
    }

    private func refresh() {
        look.selectedSegment = state.look == "light" ? 1 : state.look == "dark" ? 2 : 0
        let now = Theme.current()
        for (p, n) in [(light, now.light), (dark, now.dark)] { p.select(p.itemArray.first { $0.representedObject as? String == n }) }
        // If the chosen character is gone, point at Pip, which is what actually shows.
        let items = chara.itemArray.filter { !$0.isSeparatorItem }
        chara.select(items.first { $0.representedObject as? String == state.chara } ?? items.first { $0.representedObject as? String == Chara.pipID })
        for s in switches { s.box.state = s.isOn() ? .on : .off }
        icons.selectItem(at: state.dotIcons ? 1 : 0)
    }

    @objc private func setLook() { state.look = [nil, "light", "dark"][look.selectedSegment] }

    @objc private func setIcons() { state.dotIcons = icons.indexOfSelectedItem == 1 }

    @objc private func setChara() { state.chara = chara.selectedItem?.representedObject as? String }

    @objc private func setTheme() {
        let now = Theme.current()
        Theme.use(light: light.selectedItem?.representedObject as? String ?? now.light, dark: dark.selectedItem?.representedObject as? String ?? now.dark)
        refresh()
    }

    @objc private func toggle(_ b: NSButton) {
        switches.first { $0.box === b }?.set(b.state == .on)
        refresh()
    }

    @objc private func openFile() {
        let url = URL(fileURLWithPath: Files.home + "/.config/pipden/config.ghostty")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data("# Values here override the app's defaults (Ghostty config syntax). Press ⌘⇧, to reload after editing.\n".utf8).write(to: url)
        }
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    var charas: [String] { chara.itemTitles }
    var charaNow: String { chara.titleOfSelectedItem ?? "" }

    /// For testing: picks by name, through the same path as a real click.
    func pick(light l: String?, dark d: String?, chara c: String? = nil) {
        if let c, let i = chara.itemArray.first(where: { $0.title.hasPrefix(c) }) { chara.select(i); setChara() }
        for (p, n) in [(light, l), (dark, d)] {
            if let n, let i = p.itemArray.first(where: { $0.representedObject as? String == n }) { p.select(i); setTheme() }
        }
    }
}

/// Esc closes it too.
private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) {
        let me = SMAppService.mainApp
        do {
            if on { try me.register() } else { try me.unregister() }
        } catch {
            NSLog("pipden: login item %@", "\(error)")
        }
        // Once turned off in System Settings, it can only be turned on there.
        if on, me.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

/// Terminal colour theme (bundled with the engine). The choice goes into theme.ghostty, which the engine reads after the other config.
struct Theme {
    let name: String
    let ground: UInt32, ink: UInt32, palette: [UInt32]

    static let standard = (light: "GitHub Light Default", dark: "GitHub Dark Dimmed")   // same values as config.ghostty
    static let file = Files.dir.appendingPathComponent("theme.ghostty")

    var isDark: Bool {
        let r = Double(ground >> 16 & 255), g = Double(ground >> 8 & 255), b = Double(ground & 255)
        return 0.299 * r + 0.587 * g + 0.114 * b < 128
    }

    static func all() -> [Theme] {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("ghostty/themes"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names.filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.compactMap { n in
            guard let s = try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8) else { return nil }
            var ground: UInt32?, ink: UInt32 = 0x888888, palette = [UInt32](repeating: 0x888888, count: 8)
            for line in s.split(separator: "\n") {
                let p = line.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
                guard p.count >= 2, let v = UInt32(p[p.count - 1].replacingOccurrences(of: "#", with: ""), radix: 16) else { continue }
                switch p[0] {
                case "background": ground = v
                case "foreground": ink = v
                case "palette": if p.count == 3, let i = Int(p[1]), i < 8 { palette[i] = v }
                default: break
                }
            }
            return ground.map { Theme(name: n, ground: $0, ink: ink, palette: palette) }
        }
    }

    static func current() -> (light: String, dark: String) {
        var now = standard
        for part in ((try? String(contentsOf: file, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "theme = ", with: "").split(separator: ",") {
            if part.hasPrefix("light:") { now.light = String(part.dropFirst(6)) }
            if part.hasPrefix("dark:") { now.dark = String(part.dropFirst(5)) }
        }
        return now
    }

    @MainActor static func use(light: String, dark: String) {
        if (light, dark) == standard {
            try? FileManager.default.removeItem(at: file)
        } else {
            do { try Data("theme = light:\(light),dark:\(dark)\n".utf8).write(to: file, options: .atomic) } catch { NSLog("pipden: saving theme %@", "\(error)") }
        }
        GhosttyApp.shared.reloadConfig()
    }

    /// The text colour and six palette colours on the background colour.
    var swatch: NSImage {
        let (ground, colors) = (ground, [ink] + palette[1...6])
        return NSImage(size: NSSize(width: 52, height: 14), flipped: false) { r in
            NSColor.hex(ground).setFill()
            NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
            for (i, c) in colors.enumerated() {
                NSColor.hex(c).setFill()
                NSRect(x: 5 + i * 6, y: 4, width: 5, height: 6).fill()
            }
            return true
        }
    }
}

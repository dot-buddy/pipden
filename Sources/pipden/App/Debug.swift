#if TESTING
import AppKit
import GhosttyKit

/// Commands for checking things without taking the focus (`pipden debug <json>`). Accepted only in a test run (PIPDEN_BACKGROUND).
enum Debug {
    @MainActor private static var opened = ""
    @MainActor static func run(_ r: [String: Any], _ app: AppDelegate) -> [String: Any] {
        let text = r["text"] as? String ?? "", window = app.main.window
        guard let pane = app.store.selected?.selectedTab?.pane else { return ["error": "no terminal"] }
        let t = pane.terminal
        switch r["do"] as? String {
        case "read": return ["text": t.readText(scrollback: r["all"] as? Bool ?? false)]
        case "info":
            return ["title": window.title, "pwd": t.pwd ?? "", "window": window.windowNumber, "active": NSApp.isActive, "hidden": NSApp.isHidden,
                    "visible": window.occlusionState.contains(.visible), "inputSource": InputSource.id ?? "", "listed": app.main.sidebar.showsSelected,
                    "usage": app.main.sidebar.usages.map { ["name": $0.name, "plan": $0.plan ?? "", "windows": $0.windows.map { "\($0.label) \($0.percent.map(String.init) ?? "-")" }] }]
        case "key":
            // Same path as a real keyboard: window → performKeyEquivalent → keyDown → input method.
            let mods = NSEvent.ModifierFlags(rawValue: UInt(r["mods"] as? Int ?? 0))
            // ime: [["mark","x"],["insert","y"]] — what the input method calls during this key, in order.
            if let steps = r["ime"] as? [[String]] {
                t.fakeInputMethod = {
                    for s in steps {
                        if s[0] == "mark" { t.setMarkedText(s[1], selectedRange: NSRange(), replacementRange: NSRange()) }
                        else if s[0] == "cmd" { t.doCommand(by: Selector(s[1])) }
                        else { t.insertText(s[1], replacementRange: NSRange()) }
                    }
                }
            }
            if r["korean"] as? Bool == true { InputSource.fake = "com.apple.inputmethod.Korean.2SetKorean" }
            defer { (t.fakeInputMethod, InputSource.fake) = (nil, nil) }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: mods,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                               characters: text, charactersIgnoringModifiers: r["raw"] as? String ?? text,
                                               isARepeat: false, keyCode: UInt16(r["code"] as? Int ?? 0)) else { return ["error": "event"] }
                if type == .keyDown, !mods.isDisjoint(with: [.command, .control]), t.performKeyEquivalent(with: e) { continue }
                type == .keyDown ? t.keyDown(with: e) : t.keyUp(with: e)
            }
            return ["ok": true, "marked": t.hasMarkedText()]
        case "mark": t.setMarkedText(text, selectedRange: NSRange(), replacementRange: NSRange())
        case "insert": t.insertText(text, replacementRange: NSRange())
        case "paste": t.pasteText(text)
        case "drag":
            // Drag-selects between top-left based points [x1, y1, x2, y2].
            let p = (r["at"] as? [Double]) ?? [0, 0, 0, 0]
            let steps: [(NSEvent.EventType, Int)] = [(.leftMouseDown, 0), (.leftMouseDragged, 2), (.leftMouseUp, 2)]
            for (type, i) in steps {
                let at = t.convert(NSPoint(x: p[i], y: t.bounds.height - p[i + 1]), to: nil)
                guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                switch type {
                case .leftMouseDown: t.mouseDown(with: e)
                case .leftMouseDragged: t.mouseDragged(with: e)
                default: t.mouseUp(with: e)
                }
            }
        case "board":
            if let s = r["set"] as? String { Clipboard.write(s) }
            return ["text": Clipboard.board.string(forType: .string) ?? ""]
        case "boardFile":
            Clipboard.board.clearContents()
            if r["image"] as? Bool == true { Clipboard.board.setData(NSImage(contentsOfFile: text)?.tiffRepresentation, forType: .tiff) }
            else { Clipboard.board.writeObjects([URL(fileURLWithPath: text) as NSURL]) }
        case "resize": window.setContentSize(NSSize(width: r["w"] as? Double ?? 800, height: r["h"] as? Double ?? 600))
        case "perform": return ["ok": t.perform(text)]
        case "selection": return ["text": t.selection() ?? ""]
        case "ime": t.inputContext?.selectedKeyboardInputSource = text
        case "appearance": window.appearance = text.isEmpty ? nil : NSAppearance(named: text == "dark" ? .darkAqua : .aqua)
        case "click", "dragWindow":
            // Same path as a real mouse, in whole-window coordinates (from the top left). dragWindow takes at as [x1, y1, x2, y2].
            let p = (r["at"] as? [Double]) ?? [0, 0], h = window.contentView!.bounds.height, n = r["count"] as? Int ?? 1
            let right = r["right"] as? Bool ?? false
            func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double, _ count: Int) {
                guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: h - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) else { return }
                // The table waits for mouseUp inside mouseDown, so queue it first.
                if type == .leftMouseDown { NSApp.sendEvent(e) } else { NSApp.postEvent(e, atStart: false) }
            }
            for c in 1...n {
                if p.count == 4 { for i in 1...8 { send(.leftMouseDragged, p[0] + (p[2] - p[0]) * Double(i) / 8, p[1] + (p[3] - p[1]) * Double(i) / 8, c) } }
                send(right ? .rightMouseUp : .leftMouseUp, p.count == 4 ? p[2] : p[0], p.count == 4 ? p[3] : p[1], c)
                send(right ? .rightMouseDown : .leftMouseDown, p[0], p[1], c)
            }
        case "rows":
            // For every list row: its slot height and the height actually drawn (masks included). A difference means the row is cut off.
            func find(_ v: NSView) -> NSTableView? { v as? NSTableView ?? v.subviews.lazy.compactMap(find).first }
            guard let table = window.contentView.flatMap(find) else { return ["error": "no table"] }
            return ["rows": (0..<table.numberOfRows).map { i -> [String: Any] in
                guard let row = table.rowView(atRow: i, makeIfNecessary: false), let cell = table.view(atColumn: 0, row: i, makeIfNecessary: false) else { return [:] }
                @MainActor func draw(_ v: NSView) -> [String: Any] {
                    guard let l = v.layer else { return ["h": v.frame.height] }
                    return ["h": v.frame.height, "shown": (l.presentation() ?? l).bounds.height, "y": (l.presentation() ?? l).frame.minY, "clip": l.masksToBounds,
                            "mask": l.mask.map { "\(type(of: $0)) \($0.frame)" } ?? "", "anim": l.animationKeys() ?? [], "alpha": (l.presentation() ?? l).opacity]
                }
                return ["name": cell.toolTip ?? "", "rect": table.rect(ofRow: i).height, "y": table.rect(ofRow: i).minY, "row": draw(row), "cell": draw(cell)]
            }]
        case "phases":
            // Fakes a state per tab for screenshots: ["running","ask","idle",""]. The next poll (within seconds) puts the real one back.
            for (t, p) in zip(app.state.allTabs, r["at"] as? [String] ?? []) {
                let phase: ClaudeState.Phase? = ["running": .running, "ask": .ask, "idle": .idle][p]
                t.claude = phase.map { ClaudeState(phase: $0, sessionID: "debug", pid: 1) }
            }
            app.store.selected?.subagents = r["sub"] as? Int ?? 0
            app.store.selected?.shells = r["bg"] as? Int ?? 0
            // Per tab: subs and bgs are lists in the same order.
            for (t, n) in zip(app.state.allTabs, r["subs"] as? [Int] ?? []) { t.subagents = n }
            for (t, n) in zip(app.state.allTabs, r["bgs"] as? [Int] ?? []) { t.shells = n }
            app.state.stores.forEach { $0.changed() }
        case "usage":
            // Fakes the 5h and 7d percents for screenshots, until the next real value.
            let at = r["at"] as? [Int] ?? [0, 0], in2h = Date().timeIntervalSince1970 + 7200
            let fake = { (name: String) in Usage(name: name, windows: [.init(label: "5h", percent: at[0], reset: in2h), .init(label: "7d", percent: at[1], reset: in2h * 1.0001)]) }
            app.windows.all.forEach { $0.sidebar.show((r["names"] as? [String] ?? ["claude"]).map(fake)) }
        case "hint":
            // Same path as a held key. "lost": released while another app had the keyboard, so no event comes.
            let flags: NSEvent.ModifierFlags = text == "cmd" ? .command : text == "ctrl" ? .control : text == "cmdshift" ? [.command, .shift] : []
            if r["type"] as? Bool == true { app.windows.hints.typed() }
            else if r["look"] as? Bool != true {
                app.windows.hints.pressed = { flags }
                if r["lost"] as? Bool != true { app.windows.hints.held(flags) }
            }
            return ["rows": app.windows.all.map(\.sidebar.hinting), "tabs": app.windows.all.map(\.tabs.hinting)]
        case "digits":
            // Same path as typing them with the modifier held: "text" is the digits, "repeat" sends each one twice.
            let flags: NSEvent.ModifierFlags = r["ctrl"] as? Bool == true ? .control : .command
            for c in text {
                for again in r["repeat"] as? Bool == true ? [false, true] : [false] {
                    guard let code = USKeys.code[c], let e = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: again, keyCode: UInt16(code)) else { return ["error": "event"] }
                    if !app.windows.hints.take(e) { _ = app.windows.current.store.selected?.selectedTab?.view?.performKeyEquivalent(with: e) }
                }
            }
            if r["hold"] as? Bool != true { app.windows.hints.held([]) }
            return ["workspace": (app.windows.current.store.workspaces.firstIndex { $0 === app.windows.current.store.selected } ?? -1) + 1,
                    "tab": (app.windows.current.store.selected.flatMap { w in w.tabs.firstIndex { $0 === w.selectedTab } } ?? -1) + 1]
        case "visit":
            // A message as Dot Buddy would send it; "window" is filled in. Returns our answer.
            var m = r["message"] as? [String: Any] ?? [:]
            if m["window"] == nil { m["window"] = window.windowNumber }
            if let d = try? JSONSerialization.data(withJSONObject: m) { app.windows.visits.take(String(decoding: d, as: UTF8.self)) }
            return ["answer": app.windows.visits.answer, "window": window.windowNumber]
        case "screens":
            // Pretends these are the screens ([[x, y, w, h], …]; none: the real ones) and that they just changed.
            let list = (r["at"] as? [[Double]] ?? []).map { NSRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
            app.windows.screens = { list.isEmpty ? NSScreen.screens.map { ($0.frame, $0.visibleFrame) } : list.map { ($0, $0) } }
            app.windows.all.forEach { $0.screensChanged() }
        case "slow": Motion.slow = r["x"] as? Double ?? 1
        case "mouse":
            // Press, drag and release one at a time, to see the middle of a drag.
            let p = (r["at"] as? [Double]) ?? [0, 0], type: NSEvent.EventType = text == "down" ? .leftMouseDown : text == "up" ? .leftMouseUp : .leftMouseDragged
            guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p[0], y: window.contentView!.bounds.height - p[1]), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: 1, pressure: 1) else { return ["error": "event"] }
            window.sendEvent(e)
        case "move":   // moves the mouse over the terminal, as AppKit reports it
            for i in 0..<10 {
                guard let e = NSEvent.mouseEvent(with: .mouseMoved, location: t.convert(NSPoint(x: 60 + i * 25, y: 60 + i * 12), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { break }
                t.mouseMoved(with: e)
            }
        case "context":
            // Reads the right-click menu without opening it, or picks an item.
            let p = (r["at"] as? [Double]) ?? [0, 0]
            guard let v = window.contentView?.superview?.hitTest(NSPoint(x: p[0], y: window.frame.height - p[1])),
                  let e = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: p[0], y: window.contentView!.bounds.height - p[1]), modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return ["error": "view"] }
            let menu = sequence(first: v, next: \.superview).lazy.compactMap { $0.menu(for: e) }.first
            menu.map { $0.delegate?.menuNeedsUpdate?($0) }
            func flat(_ m: NSMenu) -> [(NSMenu, NSMenuItem)] { m.items.flatMap { i in [(m, i)] + (i.submenu.map(flat) ?? []) } }
            let all = menu.map(flat) ?? []
            if !text.isEmpty, let (m, i) = all.first(where: { $0.1.title == text }) { m.performActionForItem(at: m.index(of: i)) }
            return ["items": all.map { ($0.1.state == .on ? "✓" : "") + $0.1.title }]
        case "linkClick":
            // ⌘-click at a point in the terminal (from the top left). Returns what would open. "hover" only points, to see the underline. "option" presses ⌥ and then ⌘ with the mouse resting there. "menu" picks this item of the right-click menu instead.
            let p = (r["at"] as? [Double]) ?? [0, 0]
            var opened: [String] = []
            let real = TerminalView.open
            TerminalView.open = { opened.append($0.path.isEmpty || !$0.isFileURL ? $0.absoluteString : $0.path) }
            var revealed: [String] = []
            let show = TerminalView.reveal
            TerminalView.reveal = { revealed.append($0.path) }
            defer { (TerminalView.open, TerminalView.reveal) = (real, show) }
            let at = t.convert(NSPoint(x: p[0], y: t.bounds.height - p[1]), to: nil)
            if let pick = r["menu"] as? String {
                guard let e = NSEvent.mouseEvent(with: .rightMouseDown, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1), let m = t.menu(for: e) else { return ["error": "menu"] }
                if let i = m.items.firstIndex(where: { $0.title == pick }) { m.performActionForItem(at: i) }
                return ["items": m.items.map(\.title), "revealed": revealed]
            }
            let option = r["option"] as? Bool == true
            func flags(_ code: UInt16, _ mods: NSEvent.ModifierFlags) {
                NSEvent.keyEvent(with: .flagsChanged, location: at, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                 characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code).map(t.flagsChanged)
            }
            defer { if option { flags(0x37, .option); flags(0x3A, []) } }
            for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] where type == .mouseMoved || r["hover"] as? Bool != true {
                guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: !option ? .command : type == .mouseMoved ? [] : [.command, .option], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return ["error": "event"] }
                switch type { case .leftMouseDown: t.mouseDown(with: e); case .leftMouseUp: t.mouseUp(with: e); default: t.mouseMoved(with: e) }
                if option, type == .mouseMoved { flags(0x3A, .option); flags(0x37, [.command, .option]) }
            }
            return ["opened": opened, "revealed": revealed]
        case "pointing": return ["text": pane.pointing ?? ""]
        case "arm":
            // A workspace's × : "press" clicks it, "click" clicks elsewhere in the window (top-left based), "key" types a letter. Returns the row that shows "Close".
            let side = app.main.sidebar
            if r["press"] as? Bool == true, let ws = app.store.workspaces.first(where: { $0.name == text }) { side.pressClose(ws) }
            if let s = r["seconds"] as? Double { Sidebar.armedFor = s }
            if let p = r["click"] as? [Double] {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSEvent.mouseEvent(with: type, location: NSPoint(x: p[0], y: window.contentView!.bounds.height - p[1]), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1).map { NSApp.postEvent($0, atStart: false) }
                }
            }
            return ["armed": side.armedName, "names": app.store.workspaces.map(\.name)]
        case "shortcut":   // what a key does on some keyboard: the letter printed on it ("" if not Latin) and its position
            var mods: NSEvent.ModifierFlags = []
            for (n, m) in [("cmd", NSEvent.ModifierFlags.command), ("shift", .shift), ("ctrl", .control)] where text.contains(n) { mods.insert(m) }
            let code = UInt16(r["code"] as? Int ?? 0), key = (r["key"] as? String)?.first ?? USKeys.character[UInt32(code)]
            return ["title": ActionItem.find(key, code: code, mods)?.title ?? ""]
        case "link": return ["url": TerminalView.linkTarget(text, base: r["base"] as? String ?? Files.home)?.absoluteString ?? ""]
        case "frame": return ["x": window.frame.minX, "y": window.frame.minY, "w": window.frame.width, "h": window.frame.height]
        case "quit":
            // Calling it inside this turn would block further commands while the dialog is up.
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0.1)
        case "modal":
            guard let m = NSApp.modalWindow else { return ["open": false] }
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            let views = m.contentView.map(all) ?? []
            let texts = views.compactMap { ($0 as? NSTextField)?.stringValue }, buttons = views.compactMap { $0 as? NSButton }
            if !text.isEmpty { buttons.first { $0.title == text }?.performClick(nil) }
            return ["open": true, "texts": texts, "buttons": buttons.map(\.title)]
        case "settings":
            app.settings.show()
            if let b = r["buddy"] as? String { Chara.fakeBuddyChoice = b.isEmpty ? nil : b; app.main.sidebar.dress() }
            app.settings.pick(light: r["light"] as? String, dark: r["dark"] as? String, chara: r["chara"] as? String)
            if let l = r["look"] as? String { app.state.look = l.isEmpty ? nil : l; app.settings.show() }
            if let u = r["usageClaude"] as? Bool { app.state.usageClaude = u }
            if let u = r["usageCodex"] as? Bool { app.state.usageCodex = u }
            if let d = r["dotIcons"] as? Bool { app.state.dotIcons = d }
            let now = Theme.current()
            return ["window": app.settings.window?.windowNumber ?? 0, "light": now.light, "dark": now.dark, "themes": Theme.all().count, "look": app.state.look ?? "", "charas": app.settings.charas, "chara": app.settings.charaNow]
        case "window":
            // Makes window n the current one (keyboard and mouse checks go to it). close presses the red button.
            if let n = r["n"] as? Int, let w = app.windows.all[safe: n - 1] { app.windows.bring(w) }
            if r["close"] as? Bool == true { app.main.window.performClose(nil) }
            return ["count": app.windows.all.count, "now": (app.windows.all.firstIndex { $0 === app.main } ?? -1) + 1, "alive": MainWindow.alive,
                    "frames": app.windows.all.map { NSStringFromRect($0.window.frame) }, "ids": app.windows.all.map(\.window.windowNumber)]
        case "full":
            // Lays out as in full screen.
            app.main.fakeFull(r["on"] as? Bool == true)
        case "menu":
            let item = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.first { $0.title == text } as? ActionItem
            if r["fire"] as? Bool == true { item?.trigger() }
            _ = item.map { $0.validateMenuItem($0) }
            return ["found": item != nil, "on": item?.state == .on]
        case "panes":   // the terminals on screen, from the top left of the window
            let h = window.contentView!.bounds.height, store = app.main.store
            return ["list": store.allTabs.compactMap { tab -> [String: Any]? in
                guard let p = tab.pane, !p.isHidden else { return nil }
                let f = p.convert(p.bounds, to: nil), size = p.terminal.surface.map(ghostty_surface_size)
                return ["ref": tab.ref, "x": f.minX, "y": h - f.maxY, "w": f.width, "h": f.height, "cols": Int(size?.columns ?? 0),
                        "focus": window.firstResponder === p.terminal, "selected": tab === store.selected?.selectedTab]
            }]
        case "press":   // a click handed straight to the view under the point, as macOS does in the key window
            let p = (r["at"] as? [Double]) ?? [0, 0], at = NSPoint(x: p[0], y: window.contentView!.bounds.height - p[1])
            guard let v = window.contentView?.superview?.hitTest(NSPoint(x: p[0], y: window.frame.height - p[1])) else { return ["view": ""] }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                type == .leftMouseDown ? v.mouseDown(with: e) : v.mouseUp(with: e)
            }
            return ["view": "\(type(of: v))"]
        case "moveTab":
            let store = app.main.store
            guard let tab = store.allTabs.first(where: { $0.ref == r["surface"] as? Int }), let ws = store.workspaces.first(where: { $0.ref == r["workspace"] as? Int }) else { return ["error": "not found"] }
            store.move(tab, to: ws)
        case "tabFrames":
            let h = window.contentView!.bounds.height
            return ["list": app.main.tabs.itemFrames.map { [$0.minX, h - $0.maxY, $0.width, $0.height] }]
        case "geometry":   // where the terminal is in the window (from the top left) and the size of a cell, in points
            guard let s = t.surface else { return ["error": "no surface"] }
            let f = t.convert(t.bounds, to: nil), size = ghostty_surface_size(s), scale = window.backingScaleFactor
            return ["x": f.minX, "y": window.contentView!.bounds.height - f.maxY, "w": f.width, "h": f.height,
                    "cw": Double(size.cell_width_px) / scale, "ch": Double(size.cell_height_px) / scale, "cols": Int(size.columns), "rows": Int(size.rows)]
        case "hit":
            let p = (r["at"] as? [Double]) ?? [0, 0]
            let v = window.contentView?.superview?.hitTest(NSPoint(x: p[0], y: window.frame.height - p[1]))
            return ["view": v.map { "\(type(of: $0))" } ?? ""]
        case "hover":
            let p = (r["at"] as? [Double]) ?? [0, 0]
            let e = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
            window.contentView?.superview?.hitTest(NSPoint(x: p[0], y: window.frame.height - p[1]))?.mouseEntered(with: e)
        case "responder": return ["view": window.firstResponder.map { "\(type(of: $0))" } ?? ""]
        case "fieldType":
            // Types into the rename or find field and sends a command (insertNewline: and so on).
            guard let f = window.firstResponder as? NSTextView else { return ["error": "not a text field"] }
            if !text.isEmpty { f.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            if let c = r["cmd"] as? String { f.doCommand(by: Selector(c)) }
        case "search": pane.setSearch(text)
        case "bar": return ["shown": pane.barShown]
        case "searchLabel": return ["text": pane.searchLabel, "open": pane.searching]
        case "notes": return ["log": app.notifier.log, "badge": NSApp.dockTile.badgeLabel ?? ""]
        case "drop": return ["ok": t.drop(Clipboard.board)]
        case "problems": return ["list": GhosttyApp.problems]
        case "menus": return ["list": NSApp.mainMenu?.items.map { [$0.submenu?.title ?? ""] + ($0.submenu?.items.map(\.title) ?? []) } ?? []]
        case "windows": return ["list": NSApp.windows.filter(\.isVisible).map { ["\(type(of: $0))", $0.title, $0.windowNumber] as [Any] }]
        case "outside": app.state.allowOutside = r["on"] as? Bool ?? true
        case "resume": app.state.resumeClaude = r["on"] as? Bool ?? true
        case "programs": return ["list": app.state.allTabs.map { [$0.name, $0.isBusy ? "busy" : ""] + $0.programs }, "again": app.state.allTabs.compactMap(\.again)]
        case "update":
            let u = app.updater
            if let on = r["auto"] as? Bool { app.state.autoUpdate = on }
            if let on = r["dialogs"] as? Bool { u.dialogs = on }
            if r["check"] as? Bool == true { u.check(asked: r["asked"] as? Bool ?? true) }
            if let v = r["bubble"] as? String { app.windows.update = v.isEmpty ? nil : v }
            let bubble = app.main.sidebar.updateButton
            if r["press"] as? Bool == true { bubble?.performClick(nil) }
            return ["bubble": bubble?.toolTip ?? "", "current": Release.current, "ready": u.ready?.version ?? "", "menu": u.menuTitle, "log": u.log, "auto": app.state.autoUpdate as Any? ?? "nil"]
        case "sheet":
            guard let s = window.attachedSheet else { return ["open": false] }
            func walk(_ v: NSView) -> [NSButton] { (v as? NSButton).map { [$0] } ?? v.subviews.flatMap(walk) }
            let buttons = s.contentView.map(walk) ?? []
            if !text.isEmpty { buttons.first { $0.title == text }?.performClick(nil) }
            if r["return"] as? Bool == true {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: s.windowNumber, context: nil,
                                                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) { s.sendEvent(e) }
                }
            }
            return ["open": window.attachedSheet != nil, "buttons": buttons.map(\.title), "keys": buttons.map(\.keyEquivalent), "default": s.defaultButtonCell?.title ?? "", "key": s.isKeyWindow]
        default: return ["error": "unknown"]
        }
        return ["ok": true]
    }
}
#endif

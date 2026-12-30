import AppKit
import GhosttyKit

/// The `pipden` command. Most names and options are those of cmux, so scripts written for it need few changes.
@MainActor
struct Commands {
    struct Failure: Error { let text: String; init(_ t: String) { text = t } }

    let app: AppDelegate
    private var state: AppState { app.state }

    static let help = """
    pipden — control the terminal

      list                         workspaces, tabs and Claude state (tree --json for JSON)
      new-workspace [--name N] [--cwd D] [--command C] [--focus true]
      new-window [--name N] [--cwd D] [--command C] [--focus true]      open a window
      new-tab [--workspace W] [--name N] [--cwd D] [--command C] [--focus true] [--beside left|right]
      select-workspace --workspace W      select-tab --surface S | --tty T
      close-workspace --workspace W       close-surface [--surface S]
      rename-workspace [--workspace W] NAME    rename-tab [--surface S] NAME
      reorder-workspace --workspace W --index N
      reopen                       reopen the last closed item
      read-screen [--surface S] [--scrollback] [--lines N]
      send [--surface S] TEXT      \\n is Enter
      send-key [--surface S] KEY   enter, esc, tab, up, ctrl+c …
      notify --title T [--body B] [--desktop false] [--workspace W]
      set-status KEY TEXT [--color #hex] [--workspace W]    clear-status KEY
      set-progress VALUE --label TEXT [--workspace W]         clear-progress
      surface resume show [--workspace W]   the Claude session to resume
      agent message W [--from NAME] TEXT   talk to the Claude in that workspace
      version                      the installed version

    New workspaces open in the window of the calling tab. W and S are looked up in all windows.
    W and S are workspace:3, surface:5 or a UUID. Without them, the calling tab is used.
    """

    private struct Args {
        var words: [String] = []
        var options: [String: String] = [:]
        init(_ argv: [String]) {
            let alone: Set = ["json", "all", "scrollback", "no-focus", "quiet", "force"]
            var i = 0
            while i < argv.count {
                let a = argv[i]
                if a == "--" { words += argv[(i + 1)...]; break }
                if a.hasPrefix("--"), a.count > 2 {
                    let name = String(a.dropFirst(2))
                    if let eq = name.firstIndex(of: "=") {
                        options[String(name[..<eq])] = String(name[name.index(after: eq)...])
                    } else if alone.contains(name) || i + 1 >= argv.count {
                        options[name] = "true"
                    } else {
                        options[name] = argv[i + 1]
                        i += 1
                    }
                } else {
                    words.append(a)
                }
                i += 1
            }
        }
        func flag(_ n: String) -> Bool { options[n] == "true" || options[n] == "1" }
    }

    /// `inside`: called from one of our tabs. Anything else could use us to run commands with the permissions given to pipden, so it needs the user's consent (Settings).
    func run(_ req: [String: Any], inside: Bool) -> [String: Any] {
        let argv = req["argv"] as? [String] ?? []
        let env = req["env"] as? [String: String] ?? [:]
        #if TESTING
        if argv.first == "debug" {
            guard Env.isTest, argv.count > 1,
                  let d = try? JSONSerialization.jsonObject(with: Data(argv[1].utf8)) as? [String: Any] else { return ["err": "not a test run", "code": 2] }
            return ["out": json(Debug.run(d, app)), "code": 0]
        }
        #endif
        // Choosing a tab is allowed from outside too, so Dot Buddy can show the tab of a session; only a tab named exactly (see select-tab).
        let limited = !inside && !state.allowOutside
        guard !limited || ["ping", "select-tab"].contains(argv.first) else {
            return ["err": "this command did not come from a pipden tab. To allow it, turn on \"\(Settings.outside)\" in Settings.", "code": 4]
        }
        do {
            return ["out": try dispatch(argv, env, req["cwd"] as? String, limited: limited), "code": 0]
        } catch let f as Failure {
            return ["err": f.text, "code": 1]
        } catch {
            return ["err": "\(error)", "code": 1]
        }
    }

    /// `limited`: from outside pipden while that is not allowed in Settings. Only ping and select-tab get here then.
    private func dispatch(_ argv: [String], _ env: [String: String], _ cwd: String?, limited: Bool = false) throws -> String {
        guard let cmd = argv.first, !["help", "--help", "-h"].contains(cmd) else { return Self.help }
        var a = Args(Array(argv.dropFirst()))

        let me = env["PIPDEN_TAB_ID"].flatMap(UUID.init(uuidString:)).flatMap(state.tab)
        /// Window of the calling tab. Called from outside, the current window.
        let here = me.flatMap(state.store(of:)) ?? state.current

        func workspace() throws -> Workspace {
            // After a tab moves to another workspace, its programs still carry the first workspace id. If they name their own workspace, find it through the tab.
            if let w = a.options["workspace"], w != env["PIPDEN_WORKSPACE_ID"] || me == nil { return try find(workspace: w) }
            if let s = a.options["surface"] ?? a.options["tab"] { return state.workspace(of: try find(tab: s))! }
            if let me { return state.workspace(of: me)! }
            if let id = env["PIPDEN_WORKSPACE_ID"].flatMap(UUID.init(uuidString:)), let w = state.workspace(id) { return w }
            guard let w = here.selected else { throw Failure("no workspace") }
            return w
        }
        func tab() throws -> Tab {
            if let s = a.options["surface"] ?? a.options["tab"] { return try find(tab: s) }
            if a.options["workspace"] == nil, let me { return me }
            guard let t = try workspace().selectedTab else { throw Failure("no tab") }
            return t
        }
        /// The tab whose shell runs on this terminal device: "ttys003" or "/dev/ttys003". Programs that ended leave only the shell, which tells no tab id.
        func tab(tty name: String) throws -> Tab {
            let path = name.hasPrefix("/dev/") ? name : "/dev/" + name
            var st = stat()
            guard !name.contains("/") || name.hasPrefix("/dev/"), stat(path, &st) == 0, st.st_mode & S_IFMT == S_IFCHR,
                  let t = state.allTabs.first(where: { $0.view?.tty == UInt32(truncatingIfNeeded: st.st_rdev) }) else { throw Failure("no tab on \(name)") }
            return t
        }
        func view() throws -> TerminalView {
            guard let v = try tab().view, v.surface != nil else { throw Failure("the terminal has not started yet") }
            return v
        }
        func folder() throws -> String? {
            guard let d = a.options["cwd"] ?? a.options["working-directory"] else { return nil }
            let p = ((d as NSString).expandingTildeInPath as NSString).isAbsolutePath ? (d as NSString).expandingTildeInPath : ((cwd ?? Files.home) as NSString).appendingPathComponent(d)
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: p, isDirectory: &dir), dir.boolValue else { throw Failure("no such folder: \(p)") }
            return (p as NSString).standardizingPath
        }
        func text() throws -> String {
            guard !a.words.isEmpty else { throw Failure("no text given") }
            return a.words.joined(separator: " ")
        }

        switch cmd {
        case "ping": return a.options["outside"] == nil ? "pong" : state.allowOutside ? "yes" : "no"   // update.sh asks before it leaves its tab
        case "list", "ls": return list()
        case "list-workspaces":
            return state.workspaces.map { "\($0 === here.selected ? "*" : " ") workspace:\($0.ref)  \($0.name)\($0 === here.selected ? "  [selected]" : "")" }.joined(separator: "\n")
        case "tree": return a.flag("json") ? json(tree(env)) : list()
        case "current-workspace", "identify":
            let w = try workspace(), t = try tab()
            return json(["workspace_id": w.id.uuidString, "workspace_ref": "workspace:\(w.ref)", "surface_id": t.id.uuidString, "surface_ref": "surface:\(t.ref)"])

        case "new-workspace", "new":
            let w = here.newWorkspace(cwd: try folder() ?? cwd, name: a.options["name"] ?? a.words.first, input: a.options["command"], select: a.flag("focus"))
            return "OK workspace:\(w.ref)"
        case "new-window":
            let s = state.openWindow(cwd: try folder() ?? cwd, name: a.options["name"] ?? a.words.first, input: a.options["command"], focus: a.flag("focus"))
            return "OK workspace:\(s.workspaces[0].ref)"
        case "new-tab", "new-surface":
            let w = try workspace(), store = owner(w), shown = w.selectedTab
            let side: Store.Side? = switch a.options["beside"] { case nil: nil; case "left": .left; case "right": .right; default: throw Failure("--beside is left or right") }
            if side != nil, let shown, w.partner(of: shown) != nil { throw Failure("\(shown.name) already has a tab beside it") }
            let t = store.newTab(in: w, cwd: try folder(), name: a.options["name"], input: a.options["command"], select: a.flag("focus"))
            if let side, let shown { store.pair(t, beside: shown, on: side, select: a.flag("focus")) }
            return "OK surface:\(t.ref)"
        case "select-workspace", "select":
            if a.options["workspace"] == nil, let w = a.words.first { a.options["workspace"] = w }
            let w = try workspace()
            owner(w).select(w)
            show(w)
        case "select-tab", "focus-surface", "focus-panel":
            if a.options["surface"] == nil, let s = a.options["panel"] ?? a.words.first { a.options["surface"] = s }
            if limited, a.options["surface"] == nil, a.options["tty"] == nil { throw Failure("name the tab with --surface or --tty") }
            let t = try a.options["tty"].map(tab(tty:)) ?? tab(), w = state.workspace(of: t)!
            owner(w).select(t)
            show(w)
        case "close-workspace":
            if a.options["workspace"] == nil, let w = a.words.first { a.options["workspace"] = w }
            guard a.options["workspace"] != nil else { throw Failure("--workspace is required") }
            let w = try workspace()
            owner(w).close(w)
        case "close-surface", "close-tab", "close":
            if a.options["surface"] == nil, let s = a.words.first { a.options["surface"] = s }
            let t = try tab()
            state.store(of: t)?.close(t)
        case "reopen": if !state.reopen() { throw Failure("nothing to reopen") }
        case "rename-workspace": 
            let w = try workspace()
            owner(w).rename(w, a.words.joined(separator: " "))
        case "rename-tab": 
            let t = try tab()
            state.store(of: t)?.rename(t, a.words.joined(separator: " "))
        case "reorder-workspace":
            guard let i = a.options["index"].flatMap(Int.init) else { throw Failure("--index is required") }
            let w = try workspace()
            owner(w).move(w, to: i)

        case "read-screen":
            var lines = try view().readText(scrollback: a.flag("scrollback")).components(separatedBy: "\n")
            while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
            if let n = a.options["lines"].flatMap(Int.init) { lines = Array(lines.suffix(max(0, n))) }
            return lines.joined(separator: "\n")
        case "send": try view().type(Self.unescape(try text()))
        case "paste": try view().pasteText(try text())
        case "send-key":
            let v = try view()
            guard !a.words.isEmpty else { throw Failure("no key given") }
            for w in a.words { try Self.press(w, on: v) }

        case "notify":
            let t = try tab()
            app.windows.notify(t, title: a.options["title"] ?? state.workspace(of: t)?.name ?? "pipden",
                            body: [a.options["subtitle"], a.options["body"] ?? a.words.joined(separator: " ").nonEmpty].compactMap { $0 }.joined(separator: "\n"),
                            desktop: a.options["desktop"] != "false")
        case "mark-read": 
            let w = try workspace()
            w.tabs.forEach { owner(w).setUnread($0, false) }
        case "set-status":
            guard a.words.count >= 2 else { throw Failure("usage: set-status KEY TEXT") }
            let w = try workspace()
            let note = Workspace.Note(text: a.words.dropFirst().joined(separator: " "), color: a.options["color"])
            if w.notes[a.words[0]] != note {
                w.notes[a.words[0]] = note
                owner(w).changed()
            }
        case "clear-status":
            guard let k = a.words.first else { throw Failure("usage: clear-status KEY") }
            let w = try workspace()
            w.notes[k] = nil
            owner(w).changed()
        case "set-progress":
            let pct = a.words.first.flatMap(Double.init).flatMap { $0.isFinite ? "\(Int((min(1, max(0, $0)) * 100).rounded()))%" : nil }
            let w = try workspace()
            let next = a.options["label"] ?? pct
            // A script may send this every few seconds. Only a real change may redraw and save.
            if w.progress != next {
                w.progress = next
                owner(w).changed()
            }
        case "clear-progress":
            let w = try workspace()
            w.progress = nil
            owner(w).changed()

        case "surface":
            guard a.words.prefix(2) == ["resume", "show"] || a.words.prefix(2) == ["resume", "get"] else { throw Failure("only surface resume show is supported") }
            let tabs = a.options["surface"] == nil && a.options["workspace"] != nil ? try workspace().tabs : [try tab()]
            guard let s = tabs.compactMap(\.session).first(where: { $0.endedAt == nil }) ?? tabs.compactMap(\.session).first else { throw Failure("no session to resume") }
            if s.agent == .codex { return Codex.line(s) }
            return "cd \(ClaudeResume.quote(s.cwd)) && \(s.configDir.map { "CLAUDE_CONFIG_DIR=\(ClaudeResume.quote($0)) " } ?? "")claude --resume \(s.id)" + s.flags.map { " " + ClaudeResume.quote($0) }.joined()
        case "agent":
            guard a.words.count >= 3, a.words[0] == "message" else { throw Failure("usage: agent message WORKSPACE TEXT") }
            let target = a.words[1]
            let tabs = target.hasPrefix("surface:") ? [try find(tab: target)] : try find(workspace: target).tabs
            // Only Claude: how to tell that Codex's input box holds unsent text is not known yet.
            guard let t = tabs.first(where: { $0.claude?.agent == .claude }), let v = t.view else { throw Failure("no Claude is running in that workspace") }
            // The Enter below would answer its question, or send what the user is typing.
            guard t.claude?.phase != .ask else { throw Failure("that Claude is waiting for an answer") }
            guard !Self.hasDraft(v.readText(scrollback: false)) else { throw Failure("there is unsent text in that Claude's input box") }
            v.pasteText((a.options["from"].map { "[\($0)] " } ?? "") + a.words.dropFirst(2).joined(separator: " "))
            // Press Enter only after the paste has landed, so it goes as one message.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { v.press(keyCode: 36, mods: GHOSTTY_MODS_NONE, character: "\r") }
        default: throw Failure("unknown command: \(cmd)  (pipden help)")
        }
        return "OK"
    }

    // MARK: Lookup

    private func owner(_ w: Workspace) -> Store { state.store(of: w) ?? state.current }

    /// If the selected item is in another window, bring that window to the front.
    private func show(_ w: Workspace) {
        if owner(w) !== state.current, let m = app.windows.all.first(where: { $0.store === owner(w) }) { app.windows.bring(m) }
    }

    private func find(workspace s: String) throws -> Workspace {
        if let w = UUID(uuidString: s).flatMap({ state.workspace($0) }) { return w }
        if let n = Int(s.replacingOccurrences(of: "workspace:", with: "")), let w = state.workspaces.first(where: { $0.ref == n }) { return w }
        throw Failure("no such workspace: \(s)")
    }

    private func find(tab s: String) throws -> Tab {
        if let t = UUID(uuidString: s).flatMap({ state.tab($0) }) { return t }
        if let n = Int(s.replacingOccurrences(of: "surface:", with: "").replacingOccurrences(of: "tab:", with: "")), let t = state.allTabs.first(where: { $0.ref == n }) { return t }
        throw Failure("no such tab: \(s)")
    }

    // MARK: Output

    private func list() -> String {
        state.stores.enumerated().map { i, store in (state.stores.count > 1 ? ["window:\(i + 1)\(store === state.current ? " (current)" : "")"] : []) + store.workspaces.map { w in
            let status = WorkspaceRow.counts(w).map { "\($0.n) \($0.name)" }.joined(separator: "   ")
            let head = "\(w === store.selected ? "*" : " ") workspace:\(w.ref)  \(w.name)" + (status.isEmpty ? "" : "  [\(status)]") + (w.unread ? "  (unread)" : "")
            return ([head] + w.tabs.map { "    \($0 === w.selectedTab ? ">" : " ") surface:\($0.ref)  \($0.name)" + ($0.claude.map { "  <\($0.phase)>" + ($0.agent == .claude ? "" : " \($0.agent)") } ?? "") + "  \(($0.cwd as NSString).abbreviatingWithTildeInPath)" + (w.partner(of: $0).map { "  [beside surface:\($0.ref)]" } ?? "") }).joined(separator: "\n")
        } }.joined().joined(separator: "\n")
    }

    private func tree(_ env: [String: String]) -> [String: Any] {
        func list(_ store: Store, _ n: Int) -> [[String: Any]] { store.workspaces.enumerated().map { i, w in
            let surfaces: [[String: Any]] = w.tabs.enumerated().map { j, t in
                var d: [String: Any] = ["id": t.id.uuidString, "ref": "surface:\(t.ref)", "title": t.name, "type": "terminal", "index": j, "cwd": t.cwd,
                                        "selected": t === w.selectedTab, "unread": t.unread, "here": env["PIPDEN_TAB_ID"] == t.id.uuidString]
                if let s = t.session { d["session"] = ["id": s.id, "cwd": s.cwd, "live": t.claude != nil] }
                if let c = t.claude { d["claude"] = ["status": "\(c.phase)", "pid": Int(c.pid), "agent": c.agent.rawValue] }
                if let p = w.pair(of: t), let o = w.partner(of: t) { d["beside"] = ["ref": "surface:\(o.ref)", "side": p.left == t.id ? "left" : "right"] }
                return d
            }
            return ["id": w.id.uuidString, "ref": "workspace:\(w.ref)", "title": w.name, "custom_title": w.customName as Any? ?? NSNull(), "index": i, "selected": w === store.selected && store === state.current, "window": "window:\(n)",
                    "current_directory": w.selectedTab?.cwd ?? "", "unread": w.unread, "subagents": w.subagents, "shells": w.shells, "notes": w.notes.mapValues(\.text),
                    "panes": [["ref": "pane:\(w.ref)", "surface_count": w.tabs.count, "surfaces": surfaces]]]
        } }
        let windows = state.stores.enumerated().map { i, s in (store: s, list: list(s, i + 1)) }
        return ["windows": windows.enumerated().map { i, w in
            ["ref": "window:\(i + 1)", "index": i, "current": w.store === state.current, "selected_workspace_id": w.store.selected?.id.uuidString ?? "", "workspaces": w.list] as [String: Any]
        }, "all": windows.flatMap(\.list)]
    }

    private func json(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: Keys

    static func unescape(_ s: String) -> String {
        var out = "", esc = false
        for c in s {
            if esc {
                switch c {
                case "n", "r": out.append("\n")
                case "t": out.append("\t")
                case "\\": out.append("\\")
                default: out += "\\" + String(c)
                }
                esc = false
            } else if c == "\\" { esc = true } else { out.append(c) }
        }
        return esc ? out + "\\" : out
    }

    /// Whether Claude's input box (between two rules, starting with ❯) has text in it. Same rule as scripts/drafts.py.
    static func hasDraft(_ screen: String) -> Bool {
        let lines = screen.components(separatedBy: "\n")
        guard let i = lines.indices.last(where: { $0 > 0 && lines[$0].hasPrefix("❯") && lines[$0 - 1].hasPrefix("───") }) else { return false }
        let text = lines[i].dropFirst().trimmingCharacters(in: .whitespaces)
        return !text.isEmpty && !text.hasPrefix("Try \"") && !text.hasPrefix("Press up to edit")
    }

    private static let named: [String: (UInt32, Character?)] = [
        "enter": (36, "\r"), "return": (36, "\r"), "tab": (48, "\t"), "esc": (53, "\u{1B}"), "escape": (53, "\u{1B}"), "space": (49, " "),
        "backspace": (51, "\u{7F}"), "delete": (117, nil), "up": (126, nil), "down": (125, nil), "left": (123, nil), "right": (124, nil),
        "home": (115, nil), "end": (119, nil), "pageup": (116, nil), "pagedown": (121, nil),
    ]
    static func press(_ spec: String, on v: TerminalView) throws {
        var parts = spec.lowercased().split(whereSeparator: { $0 == "+" || $0 == "-" }).map(String.init)
        guard let key = parts.popLast() else { throw Failure("unknown key: \(spec)") }
        var mods = GHOSTTY_MODS_NONE.rawValue
        for p in parts {
            switch p {
            case "ctrl", "control", "c": mods |= GHOSTTY_MODS_CTRL.rawValue
            case "shift", "s": mods |= GHOSTTY_MODS_SHIFT.rawValue
            case "alt", "opt", "option", "meta": mods |= GHOSTTY_MODS_ALT.rawValue
            case "cmd", "command", "super": mods |= GHOSTTY_MODS_SUPER.rawValue
            default: throw Failure("unknown key: \(spec)")
            }
        }
        if let (code, ch) = named[key] { return v.press(keyCode: code, mods: ghostty_input_mods_e(mods), character: ch) }
        guard key.count == 1, let c = key.first, let code = USKeys.code[c] else { throw Failure("unknown key: \(spec)") }
        if mods == 0 { return v.type(spec.count == 1 ? spec : key) }   // "G" stays a capital
        v.press(keyCode: code, mods: ghostty_input_mods_e(mods), character: c)
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

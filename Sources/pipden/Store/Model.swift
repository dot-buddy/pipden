import AppKit

/// A Claude or Codex conversation to resume. If endedAt is set, it ended then.
struct SavedSession: Codable, Equatable {
    var id: String
    var cwd: String
    var flags: [String] = []
    var endedAt: Date?
    /// Started with Claude Code's Code Mode variable. nil: saved by a version that did not look.
    var codeMode: Bool?
    /// CLAUDE_CONFIG_DIR, if it was not ~/.claude. For Codex, CODEX_HOME if it was not ~/.codex.
    var configDir: String?
    /// nil: Claude, as everything saved before Codex was known.
    var agent: ClaudeState.Agent?
}

/// Current state of the coding agent (Claude Code or Codex) running in a tab.
struct ClaudeState: Equatable {
    enum Phase: Equatable { case running, ask, idle }
    enum Agent: String, Codable { case claude, codex }
    var phase: Phase
    var sessionID: String
    var pid: Int32
    var name: String?
    var remote = false
    /// Claude says it has background commands running.
    var shells = false
    /// The background job this Claude handed its conversation to.
    var jobPid: Int32? = nil
    var agent: Agent = .claude
}

@MainActor
final class Tab {
    let id: UUID
    var customName: String?
    /// Title set by the shell or a program.
    var title = ""
    var cwd: String
    var unread = false
    var claude: ClaudeState?
    /// Subagents and background commands its Claude has running.
    var subagents = 0, shells = 0
    var session: SavedSession?
    /// Command to type once when it is created.
    var startInput: String?
    var pane: TerminalPane?
    var view: TerminalView? { pane?.terminal }
    /// Short number for use from outside (surface:5). Assigned again at every launch.
    let ref: Int
    private static var lastRef = 0

    init(id: UUID = UUID(), cwd: String, customName: String? = nil, startInput: String? = nil) {
        self.id = id
        self.cwd = cwd
        self.customName = customName
        self.startInput = startInput
        Self.lastRef += 1
        ref = Self.lastRef
    }

    var name: String {
        if let customName { return customName }
        // Codex puts its spinner, a blinking "Action Required" and the folder around the name of its conversation.
        if claude?.agent == .codex {
            let t = Codex.name(inTitle: title, cwd: cwd)
            return t.isEmpty ? (cwd == Files.home ? "~" : (cwd as NSString).lastPathComponent) : t
        }
        // The progress mark Claude puts before its title (✳ ⠂ …) is replaced by our state square.
        let t = title.drop { $0 == "✳" || $0 == " " || ("\u{2800}"..."\u{28FF}").contains($0) || "·✢✶✻✽*◐◓◑◒".contains($0) }
        // From a "user@mac:folder" title set by the shell, use only the folder.
        if t.isEmpty || t.range(of: "^[^ @]+@[^ :]+:", options: .regularExpression) != nil {
            return cwd == Files.home ? "~" : (cwd as NSString).lastPathComponent
        }
        return String(t)
    }

    /// Whether something is working now. An idle Claude does not count, since reopening resumes it.
    var isBusy: Bool {
        if let claude { return claude.phase != .idle }
        return view?.foreground != nil
    }

    /// Programs that end with this tab, background jobs included.
    var programs: [String] { view?.tty.map { Processes.all(on: $0, claude: claude?.pid) } ?? [] }

    /// The command in front, typed again when the app reopens because ending it loses nothing (`Processes.again`), such as caffeinate.
    var again: String? { claude == nil ? view?.foregroundGroup.flatMap(Processes.again) : nil }

    /// What quitting the app ends for good: the programs, without the one that comes back.
    var stopping: [String] {
        guard let tty = view?.tty else { return [] }
        return Processes.all(on: tty, claude: claude?.pid, except: again == nil ? nil : view?.foregroundGroup)
    }

    /// Nothing is lost if the app restarts now: no Claude reply or program is cut off, unless it comes back.
    var canRestart: Bool { (!isBusy || again != nil) && subagents == 0 && shells == 0 && claude?.shells != true && stopping.isEmpty }
}

@MainActor
final class Workspace {
    struct Note: Codable, Equatable { var text: String; var color: String? }

    let id: UUID
    /// Short number for use from outside (workspace:3).
    let ref: Int
    var customName: String?
    /// Colour mark (a `Label` name).
    var label: Label?
    var tabs: [Tab] = []
    var selectedTabID: UUID?
    /// Text attached with set-status. Shown in key order.
    var notes: [String: Note] = [:]
    var progress: String?
    var subagents = 0
    var shells = 0
    /// Tabs shown side by side. The two are next to each other in `tabs`, left first. A tab is in one pair at most.
    var pairs: [Pair] = []

    struct Pair: Codable, Equatable {
        var left: UUID
        var right: UUID
        /// The share of the width the left one gets.
        var ratio = 0.5
    }

    init(id: UUID = UUID(), ref: Int, customName: String? = nil) {
        self.id = id
        self.ref = ref
        self.customName = customName
    }

    var selectedTab: Tab? { tabs.first { $0.id == selectedTabID } ?? tabs.first }
    var name: String { customName ?? selectedTab?.name ?? L("New Workspace") }
    var unread: Bool { tabs.contains { $0.unread } }

    func pair(of tab: Tab) -> Pair? { pairs.first { $0.left == tab.id || $0.right == tab.id } }
    func partner(of tab: Tab) -> Tab? {
        guard let p = pair(of: tab) else { return nil }
        let other = p.left == tab.id ? p.right : p.left
        return tabs.first { $0.id == other }
    }

    /// Drops pairs whose tabs are gone or no longer next to each other. If the two changed places, they change sides.
    func tidyPairs() {
        var seen = Set<UUID>()
        pairs = pairs.compactMap { p in
            guard let l = tabs.firstIndex(where: { $0.id == p.left }), let r = tabs.firstIndex(where: { $0.id == p.right }), abs(l - r) == 1,
                  !seen.contains(p.left), !seen.contains(p.right) else { return nil }
            seen.formUnion([p.left, p.right])
            return l < r ? p : Pair(left: p.right, right: p.left, ratio: 1 - p.ratio)
        }
    }

    /// Where to insert a tab so that it does not come between the two of a pair.
    func insertionIndex(_ i: Int) -> Int {
        let i = min(max(0, i), tabs.count)
        guard i > 0, i < tabs.count, pair(of: tabs[i])?.right == tabs[i].id else { return i }
        return i + 1
    }
    /// The extra line under the name.
    var noteLine: String { (notes.sorted { $0.key < $1.key }.map(\.value.text) + [progress].compactMap { $0 }).joined(separator: " · ") }
}

/// Colours for workspaces.
enum Label: String, CaseIterable {
    case red, orange, yellow, green, teal, blue, purple, pink
}

// MARK: - Saved format

struct SavedTab: Codable {
    var id: UUID
    var customName: String?
    var title: String
    var cwd: String
    var unread: Bool
    var session: SavedSession?
    /// The command to type again when the app reopens (`Tab.again`). Saved only on quitting.
    var again: String?
}

struct SavedWorkspace: Codable {
    var id: UUID
    var ref: Int
    var customName: String?
    var tabs: [SavedTab]
    var selectedTabID: UUID?
    var notes: [String: Workspace.Note]?
    var label: String?
    var pairs: [Workspace.Pair]?
}

/// One closed item: a single tab (tabIndex), a whole window (window), or a whole workspace if neither is set.
struct ClosedItem: Codable {
    var workspace: SavedWorkspace
    var workspaceIndex: Int
    var tabIndex: Int?
    var windowID: UUID?
    /// The window, if it was closed as a whole.
    var window: SavedWindow?
}

struct SavedWindow: Codable {
    var id: UUID
    var workspaces: [SavedWorkspace]
    var selectedID: UUID?
    var sidebarWidth: Double?
    var sidebarHidden: Bool?
    var frame: String?

    /// Marks Claudes whose end time matches as ones to resume.
    mutating func revive(_ when: (Date) -> Bool) {
        for w in workspaces.indices {
            for t in workspaces[w].tabs.indices {
                if let end = workspaces[w].tabs[t].session?.endedAt, when(end) { workspaces[w].tabs[t].session?.endedAt = nil }
            }
        }
    }
}

struct SavedState: Codable {
    var version = 1
    var workspaces: [SavedWorkspace]
    var selectedID: UUID?
    var closed: [ClosedItem]
    var nextRef: Int
    var sidebarWidth: Double?
    var sidebarHidden: Bool?
    var confirmQuit: Bool?
    var confirmClose: Bool?
    var notifyBody: Bool?
    var resumeClaude: Bool?
    var autoUpdate: Bool?
    var allowOutside: Bool?
    /// Claude folders other than ~/.claude seen so far.
    var claudeDirs: [String]?
    var look: String?
    var chara: String?
    var usageClaude: Bool?
    var usageCodex: Bool?
    var dotIcons: Bool?
    /// The workspaces above belong to the first window; the other windows go here.
    var windowID: UUID?
    var frame: String?
    var windows: [SavedWindow]?
    var activeWindow: UUID?
}

import Darwin
import Foundation

/// What runs in a terminal, for deciding whether a restart or a closed tab would interrupt something.
enum Processes {
    private static let shells: Set = ["zsh", "bash", "sh", "fish", "login", "nu", "tcsh", "csh", "ksh", "dash", "elvish", "xonsh", "pwsh"]
    /// Helpers that live as long as the shell or Claude and lose nothing when they end. One the person started at the prompt is theirs and counts:
    /// a tab kept the Mac awake with caffeinate -dis, and an update ended it (2026-12-21).
    private static let helpers = ["gitstatusd", "caffeinate"]
    /// Commands that lose nothing when they end with the app, and start again when it reopens. Each is the start of a command line.
    private static let builtInAgain = [["caffeinate"], ["pmset", "noidle"]]
    /// More of them, one per line, for example `tail -f` or `npm run dev`. `#` starts a note.
    static let againFile = Files.home + "/.config/pipden/restart"

    private static func info(of pid: pid_t) -> kinfo_proc? {
        // Not proc_pidinfo: it says nothing about login, which runs as root between us and the shell.
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    static func parent(of pid: pid_t) -> pid_t? { info(of: pid)?.kp_eproc.e_ppid }

    /// Started by the person at a shell's prompt: the shell is its parent and it leads its own process group, as job control gives every command line one.
    /// Helpers started by a prompt theme or by Claude, and ones left behind by a Claude that ended (their parent is then launchd), are not.
    static func isJob(_ pid: pid_t) -> Bool {
        guard let i = info(of: pid), i.kp_eproc.e_pgid == pid, let name = ClaudeWatch.processName(i.kp_eproc.e_ppid) else { return false }
        return shells.contains(name.replacingOccurrences(of: "-", with: ""))
    }

    static func isInside(_ pid: pid_t, of ancestor: pid_t) -> Bool {
        var p: pid_t? = pid
        for _ in 0..<64 {
            guard let now = p, now > 1 else { return false }
            if now == ancestor { return true }
            p = parent(of: now)
        }
        return false
    }

    /// The name of a program at work, nil for a shell at its prompt. A script is called "bash" too, but it was started with a file or a command.
    static func work(_ pid: pid_t) -> String? {
        guard let name = ClaudeWatch.processName(pid), !helpers.contains(where: name.hasPrefix) || isJob(pid) else { return nil }
        guard shells.contains(name.replacingOccurrences(of: "-", with: "")) else { return name }
        let args = ClaudeWatch.launch(of: pid).arguments
        var i = 1
        while i < args.count {
            if ["--rcfile", "--init-file", "-C", "--init-command"].contains(args[i]) { i += 2; continue }   // options of an interactive shell that take a value
            if !args[i].hasPrefix("-"), !args[i].hasPrefix("+") { return args[1].hasPrefix("-") ? name : (args[i] as NSString).lastPathComponent }
            i += 1
        }
        return nil
    }

    /// The shell waits for a command. `group`: the terminal's foreground group. Nothing else may be in it: fzf opened by a shell's key binding runs in the shell's own group.
    static func atPrompt(_ group: pid_t) -> Bool {
        let all = list(UInt32(PROC_PGRP_ONLY), UInt32(group))
        return all.contains(group) && all.allSatisfy { work($0) == nil }
    }

    /// Everything at work on a terminal, background jobs included, and the commands Claude left running. Claude itself, its servers and a script that started it do not count: they come back with it.
    /// `except`: a process group left out, the command that comes back (`again`).
    static func all(on tty: UInt32, claude: pid_t?, except: pid_t? = nil) -> [String] {
        var out: [String] = []
        for pid in list(UInt32(PROC_TTY_ONLY), tty) where claude.map({ !isInside(pid, of: $0) && !isInside($0, of: pid) }) ?? true {
            if let except, info(of: pid)?.kp_eproc.e_pgid == except { continue }
            if let n = work(pid), !out.contains(n) { out.append(n) }
        }
        if let claude, list(UInt32(PROC_PPID_ONLY), UInt32(claude)).contains(where: { ClaudeWatch.launch(of: $0).arguments.contains { $0.contains("/shell-snapshots/") } }) {
            out.append(L("a background command of Claude"))
        }
        return out
    }

    /// The command line to type again after the app reopens, if the job in front (`group`) is one that loses nothing by ending: see `builtInAgain` and `againFile`.
    /// A script runs as its interpreter (node /opt/homebrew/bin/npm run dev), so the line also matches without the first word.
    static func again(_ group: pid_t) -> String? {
        guard isJob(group) else { return nil }
        let args = ClaudeWatch.launch(of: group).arguments
        guard !args.isEmpty, !args.contains(where: { $0.unicodeScalars.contains { $0.properties.generalCategory == .control } }) else { return nil }
        let base = { (a: ArraySlice<String>) in [(a.first.map { ($0 as NSString).lastPathComponent } ?? "")] + a.dropFirst() }
        let forms = [base(args[...])] + (args.count > 1 ? [base(args.dropFirst())] : [])
        guard (builtInAgain + userAgain()).contains(where: { line in forms.contains { $0.starts(with: line) } }) else { return nil }
        return args.map(ClaudeResume.quote).joined(separator: " ")
    }

    private static func userAgain() -> [[String]] {
        guard let text = try? String(contentsOfFile: againFile, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let words = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map { $0.split(separator: " ").map(String.init) } ?? []
            return words.isEmpty ? nil : words
        }
    }

    static func list(_ kind: UInt32, _ of: UInt32) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 256)
        let n = Int(proc_listpids(kind, of, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))) / MemoryLayout<pid_t>.size
        return pids.prefix(max(0, n)).filter { $0 > 0 }
    }
}

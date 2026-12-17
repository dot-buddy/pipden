import Darwin
import Foundation

/// What runs in a terminal, for deciding whether a restart or a closed tab would interrupt something.
enum Processes {
    private static let shells: Set = ["zsh", "bash", "sh", "fish", "login", "nu", "tcsh", "csh", "ksh", "dash", "elvish", "xonsh", "pwsh"]
    /// Helpers that live as long as the shell or Claude and lose nothing when they end.
    private static let helpers = ["gitstatusd", "caffeinate"]

    static func parent(of pid: pid_t) -> pid_t? {
        // Not proc_pidinfo: it says nothing about login, which runs as root between us and the shell.
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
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
        guard let name = ClaudeWatch.processName(pid), !helpers.contains(where: name.hasPrefix) else { return nil }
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
    static func all(on tty: UInt32, claude: pid_t?) -> [String] {
        var out: [String] = []
        for pid in list(UInt32(PROC_TTY_ONLY), tty) where claude.map({ !isInside(pid, of: $0) && !isInside($0, of: pid) }) ?? true {
            if let n = work(pid), !out.contains(n) { out.append(n) }
        }
        if let claude, list(UInt32(PROC_PPID_ONLY), UInt32(claude)).contains(where: { ClaudeWatch.launch(of: $0).arguments.contains { $0.contains("/shell-snapshots/") } }) {
            out.append(L("a background command of Claude"))
        }
        return out
    }

    static func list(_ kind: UInt32, _ of: UInt32) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 256)
        let n = Int(proc_listpids(kind, of, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))) / MemoryLayout<pid_t>.size
        return pids.prefix(max(0, n)).filter { $0 > 0 }
    }
}

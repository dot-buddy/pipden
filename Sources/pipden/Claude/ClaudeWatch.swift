import CoreServices
import Darwin
import Foundation

/// Reads <Claude folder>/sessions/<pid>.json, which Claude Code writes per session. Gives us the state without hooks.
struct LiveSession: Equatable {
    var pid: Int32
    var id: String
    var cwd: String
    var status: String
    var name: String?
    var updatedAt: Double
    /// Connected remotely (phone or web).
    var remote: Bool
    /// Number of the terminal device it runs on. This is how it is matched to a tab.
    var tty: UInt32
    /// The Claude folder it uses (`Files.claudeDirs`).
    var dir: String
    /// Set on a background job's file: its job id. Such a file is never a tab's own.
    var job: String? = nil
    /// Set when this Claude handed its conversation to a background job and only shows it now.
    var parked: String? = nil
    /// Pid of that job, which runs the hooks from then on.
    var jobPid: Int32? = nil
}

/// One tool's limits, shown at the bottom of the sidebar: how much of each window (5h, 7d) is used and when it starts over.
struct Usage: Equatable {
    struct Window: Equatable {
        var label: String
        var percent: Int?
        /// When it starts over (seconds since 1970), 0 if not known.
        var reset: Double
    }
    /// "claude" or "codex".
    var name: String
    /// What the account pays for, if the tool says.
    var plan: String?
    var windows: [Window]
}

@MainActor
final class ClaudeWatch {
    var onSessions: (([LiveSession]) -> Void)?
    var onUsageFiles: (() -> Void)?
    /// Terminals of the tabs in which we see no Claude.
    var quietTTYs: () -> [UInt32] = { [] }
    /// A new Claude folder was found.
    var onDir: (() -> Void)?
    private var stream: FSEventStreamRef?
    private var timer: Timer?
    private var last: [LiveSession] = []

    func start() {
        listen()
        // A process can die without its file changing.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.learn(); self?.refresh() }
        }
        refresh()
    }

    /// Someone who sets CLAUDE_CONFIG_DIR does it in the shell, where the app cannot see it. So look at what runs in the tabs.
    private func learn() {
        var found = false
        for tty in quietTTYs() {
            for pid in Processes.list(UInt32(PROC_TTY_ONLY), tty) {
                guard let v = Self.launch(of: pid).environment.first(where: { $0.hasPrefix("CLAUDE_CONFIG_DIR=/") })?.dropFirst(18) else { continue }
                let dir = String(v)   // unchanged: Claude keeps a separate login per exact value
                if !Files.claudeDirs.contains(dir), FileManager.default.fileExists(atPath: dir + "/sessions") { Files.claudeDirs.append(dir); found = true }
            }
        }
        if found { listen(); onDir?() }
    }

    private func listen() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        let paths = Files.claudeDirs.map { $0 + "/sessions" } + [Files.usageDir]
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, count, paths, _, _ in
            let me = Unmanaged<ClaudeWatch>.fromOpaque(info!).takeUnretainedValue()
            // The hooks write their files every few seconds. Those do not say anything about sessions.
            let list = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            let sessions = (0..<count).contains { strstr(list[$0], "/pipden-usage") == nil }
            MainActor.assumeIsolated { sessions ? me.refresh() : me.onUsageFiles?() }
        }, &ctx, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    func refresh() {
        last = Self.readSessions(last)
        onSessions?(last)
        onUsageFiles?()
    }

    /// `before`: what was read last time. Claude rewrites its file in place, so a file read halfway keeps its previous state instead of looking like Claude ended.
    nonisolated static func readSessions(_ before: [LiveSession] = []) -> [LiveSession] {
        let files = Files.claudeDirs.flatMap { dir in ((try? FileManager.default.contentsOfDirectory(atPath: dir + "/sessions")) ?? []).map { (dir, $0) } }
        let read: [LiveSession] = files.compactMap { dir, name in
            guard name.hasSuffix(".json"), let pid = Int32(name.dropLast(5)), let (tty, born) = terminal(of: pid),
                  let data = Files.small("\(dir)/sessions/\(name)") else { return nil }
            guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return before.first { $0.pid == pid && $0.tty == tty } }
            let kind = d["kind"] as? String ?? "interactive"
            guard let id = d["sessionId"] as? String, kind == "interactive" || kind == "bg" else { return nil }
            // Claude crashed and another program got the pid of the file it left behind: born later than the file.
            if let at = (d["startedAt"] as? NSNumber)?.doubleValue, born > at / 1000 + 5 { return nil }
            return LiveSession(pid: pid, id: id, cwd: d["cwd"] as? String ?? Files.home, status: d["status"] as? String ?? "idle",
                               name: d["name"] as? String, updatedAt: (d["updatedAt"] as? NSNumber)?.doubleValue ?? 0,
                               remote: d["bridgeSessionId"] is String, tty: tty, dir: dir,
                               job: kind == "bg" ? d["jobId"] as? String ?? "" : nil, parked: d["parkedJobId"] as? String)
        }
        // A Claude that handed its conversation to a background job stops updating its own file, which stays "busy".
        // The job's file has the state, the name and the conversation to resume.
        let jobs = Dictionary(read.compactMap { s in s.job.map { ($0, s) } }, uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
        return read.map { s in
            guard let parked = s.parked, let job = jobs[parked] else { return s }
            var s = s
            (s.id, s.cwd, s.status, s.name, s.updatedAt, s.remote, s.jobPid) = (job.id, job.cwd, job.status, job.name, job.updatedAt, job.remote, job.pid)
            return s
        }
    }

    /// Terminal device and birth time of a live process. nil if it is dead or has no terminal.
    nonisolated static func terminal(of pid: Int32) -> (tty: UInt32, born: Double)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.e_tdev != UInt32.max, info.e_tdev != 0 else { return nil }
        return (info.e_tdev, Double(info.pbi_start_tvsec))
    }

    nonisolated static func processName(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buf, 256) > 0 ? String(cString: buf) : nil
    }

    /// What a process was started with.
    nonisolated static func launch(of pid: Int32) -> (arguments: [String], environment: [String]) {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return ([], []) }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return ([], []) }
        let argc = buf.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // [argc][executable path][several 0s][argument 0][0][argument 1]…[0][variable 1][0]…[0][0]
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }
        while i < size, buf[i] == 0 { i += 1 }
        var out: [String] = []
        while i < size, out.count < argc || buf[i] != 0 {
            let end = buf[i...].firstIndex(of: 0) ?? size
            out.append(String(decoding: buf[i..<end], as: UTF8.self))
            i = end + 1
        }
        return (Array(out.prefix(argc)), Array(out.dropFirst(argc)))
    }

    /// The current folder of a process.
    nonisolated static func directory(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }.nonEmpty
    }

    // MARK: Usage and agents (files written by hooks)

    nonisolated static func readUsage() -> Usage? {
        guard let data = Files.small(Files.usageDir + "/usage.json"),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // "-" comes when the account has no such window.
        return Usage(name: "claude", windows: [
            .init(label: "5h", percent: (d["5h"] as? NSNumber)?.intValue, reset: (d["r5"] as? NSNumber)?.doubleValue ?? 0),
            .init(label: "7d", percent: (d["7d"] as? NSNumber)?.intValue, reset: (d["r7"] as? NSNumber)?.doubleValue ?? 0),
        ])
    }

    /// Files under <kind>/<workspace>/ whose content (a Claude pid) is alive. The folder is the workspace where the tab was born, so the pid decides which workspace it belongs to.
    nonisolated static func liveFiles(_ kind: String) -> [(workspace: UUID?, pid: Int32)] {
        let root = "\(Files.usageDir)/\(kind)"
        guard let walk = FileManager.default.enumerator(atPath: root) else { return [] }
        var out: [(UUID?, Int32)] = []
        for case let rel as String in walk {
            if let t = Files.small(root + "/" + rel).map({ String(decoding: $0, as: UTF8.self) }),
               let pid = Int32(t.trimmingCharacters(in: .whitespacesAndNewlines)), kill(pid, 0) == 0 || errno == EPERM {
                out.append((UUID(uuidString: String(rel.prefix { $0 != "/" })), pid))
            }
        }
        return out
    }
}

import Foundation

/// What a status line script tells us about one session, in <status folder>/<Claude pid>.json (docs/integrations.md).
/// The file may also have the folder, branch, PR, model, context, cost and time. Unknown fields are ignored.
struct StatusLine: Equatable {
    struct Account: Equatable { var email: String?, org: String? }
    var account: Account?

    /// nil until the script has run for this session: after /clear or a resume the old values must not stay.
    static func read(_ c: ClaudeState) -> StatusLine? {
        guard c.agent == .claude, let data = Files.small(Files.status.appendingPathComponent("\(c.pid).json").path),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], d["session"] as? String == c.sessionID else { return nil }
        let email = (d["email"] as? String)?.nonEmpty, org = (d["org"] as? String)?.nonEmpty
        return StatusLine(account: email == nil && org == nil ? nil : Account(email: email, org: org))
    }
}

/// The folder the script writes to. `<tty>.tab` files tell it which terminals we draw; anywhere else (tmux, another terminal) it prints its usual two lines.
@MainActor
final class StatusFiles {
    var onChange: (() -> Void)?
    private var source: DispatchSourceFileSystemObject?
    private var marked: Set<String> = []
    private var names: [UInt32: String] = [:], pids: Set<Int32> = []
    private let fm = FileManager.default

    func start() {
        // Files of an earlier run belong to Claudes that are gone.
        clear()
        try? fm.createDirectory(at: Files.status, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(Files.status.path, O_EVTONLY)
        guard fd >= 0 else { return }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source?.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.onChange?() } }
        source?.setCancelHandler { Darwin.close(fd) }
        source?.resume()
    }

    /// Marks the terminals of our tabs and removes what ended sessions left behind.
    func sync(ttys: [UInt32], claudes: Set<Int32>? = nil) {
        // Looking up a name reads /dev, so keep it.
        for t in ttys where names[t] == nil { names[t] = devname(dev_t(bitPattern: t), S_IFCHR).map { String(cString: $0) } }
        let now = Set(ttys.compactMap { names[$0] })
        for t in marked.subtracting(now) { try? fm.removeItem(at: Files.status.appendingPathComponent(t + ".tab")) }
        for t in now.subtracting(marked) { fm.createFile(atPath: Files.status.appendingPathComponent(t + ".tab").path, contents: nil) }
        marked = now
        guard let claudes, claudes != pids else { return }
        pids = claudes
        for name in (try? fm.contentsOfDirectory(atPath: Files.status.path)) ?? [] {
            // "<pid>.json", or ".<pid>.XXXXXX" while it is being written.
            guard let pid = name.split(separator: ".").first.flatMap({ Int32($0) }), kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? fm.removeItem(at: Files.status.appendingPathComponent(name))
        }
    }

    func clear() { try? fm.removeItem(at: Files.status) }
}

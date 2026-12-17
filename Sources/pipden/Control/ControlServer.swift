import Foundation

/// Control socket. Takes one line of JSON and answers with one line of JSON. Only this user can open it (0600).
final class ControlServer: @unchecked Sendable {
    private let path: String
    private let handle: @MainActor ([String: Any], _ inside: Bool) -> [String: Any]
    private var fd: Int32 = -1

    init(path: String, handle: @escaping @MainActor ([String: Any], _ inside: Bool) -> [String: Any]) {
        self.path = path
        self.handle = handle
    }

    private static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        _ = withUnsafeMutablePointer(to: &addr.sun_path) { p in
            path.withCString { strcpy(UnsafeMutableRawPointer(p).assumingMemoryBound(to: CChar.self), $0) }
        }
        return addr
    }

    /// Whether a running pipden already answers on that socket.
    static func isAlive(_ path: String) -> Bool {
        guard var addr = address(path) else { return false }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(s) }
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        } == 0
    }

    func start() {
        guard var addr = Self.address(path) else { return NSLog("pipden: socket path is too long %@", path) }
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let old = umask(0o077)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard ok == 0, listen(fd, 32) == 0 else { return NSLog("pipden: failed to open socket %d", errno) }
        signal(SIGPIPE, SIG_IGN)
        let server = fd
        Thread.detachNewThread { [self] in
            while true {
                let c = accept(server, nil, nil)
                if c < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    return
                }
                _ = fcntl(c, F_SETFD, FD_CLOEXEC)
                // Run separately so a silent connection does not block other commands.
                DispatchQueue.global().async { self.serve(c) }
            }
        }
    }

    func stop() {
        unlink(path)
        close(fd)
    }

    /// Whether the caller was started in one of our tabs: this app is among its ancestors. Programs that moved away (a daemon, a tmux server) do not count.
    private static func isInside(_ c: Int32) -> Bool {
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(c, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { return false }
        return Processes.isInside(pid, of: getpid())
    }

    private func serve(_ c: Int32) {
        defer { close(c) }
        let inside = Self.isInside(c)
        var limit = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var data = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while data.last != 10 {
            let n = read(c, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
            if data.count > 16 << 20 { return }
        }
        guard let req = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        nonisolated(unsafe) let input = req
        nonisolated(unsafe) var output: [String: Any] = [:]
        DispatchQueue.main.sync { MainActor.assumeIsolated { output = handle(input, inside) } }
        var out = (try? JSONSerialization.data(withJSONObject: output)) ?? Data("{}".utf8)
        out.append(10)
        out.withUnsafeBytes { p in
            var sent = 0
            while sent < p.count {
                let n = write(c, p.baseAddress! + sent, p.count - sent)
                if n <= 0 { return }
                sent += n
            }
        }
    }
}

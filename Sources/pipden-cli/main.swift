// Controls pipden from outside. Passes its arguments to the app and prints the answer.
import Foundation

func fail(_ s: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data(("pipden: " + s + "\n").utf8))
    exit(code)
}

let env = ProcessInfo.processInfo.environment
let path = env["PIPDEN_SOCKET"] ?? NSHomeDirectory() + "/Library/Application Support/pipden/control.sock"
var argv = Array(CommandLine.arguments.dropFirst())

// Answered here, so it works while the app is closed. This command is Contents/Helpers/pipden in the app; ~/.local/bin/pipden links to it.
if let first = argv.first, ["version", "--version", "-v"].contains(first) {
    let contents = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
    guard let plist = contents?.appendingPathComponent("Info.plist"), let info = NSDictionary(contentsOf: plist), let version = info["CFBundleShortVersionString"] as? String else { fail("this command is not inside pipden.app") }
    print("pipden " + version)
    exit(0)
}
// If the last argument is "-", use standard input as the text.
if argv.last == "-" { argv[argv.count - 1] = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self) }

var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { fail("socket path is too long") }
_ = withUnsafeMutablePointer(to: &addr.sun_path) { p in path.withCString { strcpy(UnsafeMutableRawPointer(p).assumingMemoryBound(to: CChar.self), $0) } }
let fd = socket(AF_UNIX, SOCK_STREAM, 0)
let ok = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard ok == 0 else { fail("pipden is not running", 3) }

let req: [String: Any] = ["argv": argv, "cwd": FileManager.default.currentDirectoryPath, "env": env.filter { $0.key.hasPrefix("PIPDEN_") }]
var data = try JSONSerialization.data(withJSONObject: req)
data.append(10)
let h = FileHandle(fileDescriptor: fd)
try h.write(contentsOf: data)
guard let answer = try h.readToEnd(), let res = try JSONSerialization.jsonObject(with: answer) as? [String: Any] else { fail("no answer") }
if let out = res["out"] as? String, !out.isEmpty { print(out) }
if let err = res["err"] as? String { fail(err, (res["code"] as? NSNumber)?.int32Value ?? 1) }

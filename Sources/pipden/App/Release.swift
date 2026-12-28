import AppKit
import CryptoKit

/// Finding, checking and unpacking a new version. The same scheme as Dot Buddy's Update.swift.
///
/// Release side (.github/workflows/release.yml): the zip is signed with an Ed25519 key and the signature is uploaded next to it as <zip>.sig2. (<zip>.sig is made with the first key, for versions before 0.1.3, which know only that one.)
/// This side: the latest tag on github.com, the zip and its .sig2, then the signature, bundle id, version and code signature of the app inside.
/// Nothing but the app version (User-Agent) is sent.
struct Release: Sendable {
    let version: String, page: URL, zip: URL, sig: URL

    static let repo = "https://github.com/dot-buddy/pipden"
    private static let base = Env.test("PIPDEN_UPDATE_BASE") ?? repo
    private static let publicKey = Env.test("PIPDEN_UPDATE_KEY") ?? "6j5CIdTgc1vfx8kSBWgiMEYS/QOHTCH6bJBpAU2nzoM="

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    /// The version on disk now, which can be newer than `current`: brew or the one-line installer can replace the app while it runs.
    static var installed: String {
        let disk = (NSDictionary(contentsOf: Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")) as? [String: Any])?["CFBundleShortVersionString"] as? String
        return disk.map { isNewer($0, than: current) ? $0 : current } ?? current
    }
    /// Built by the release workflow. A copy built from source never replaces itself.
    static let isOurs = Bundle.main.infoDictionary?["PipdenBuild"] as? String == "release" || Env.test("PIPDEN_UPDATE_BASE") != nil

    enum Failure: LocalizedError {
        case network(String), none, signature, bundle(String), folder(String), system(String), install(String)
        var errorDescription: String? {
            switch self {
            case .network(let s): L("Could not reach GitHub: \(s)")
            case .none: L("There is no release with a signed download.")
            case .signature: L("The signature of the download does not match, so it was not installed.")
            case .bundle(let s): L("The downloaded app is not what we expected (\(s)), so it was not installed.")
            case .folder(let s): L("pipden cannot write to \(s). Move the app to your Applications folder, or install the update by hand.")
            case .system(let s): L("The new version needs macOS \(s) or later.")
            case .install(let s): L("Installing the update failed (\(s)).")
            }
        }
    }

    /// "0.10.0" is newer than "0.9.3".
    static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    /// The latest release. Follows the redirect of github.com/…/releases/latest: the REST API allows 60 anonymous calls an hour for a whole office.
    static func latest() async throws -> Release {
        let (_, res) = try await get(base + "/releases/latest", head: true)
        guard let page = res.url, page.path.contains("/releases/tag/") else { throw Failure.none }   // no release yet: it stays on /releases
        let tag = page.lastPathComponent, v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard v.range(of: #"^\d+(\.\d+){1,3}$"#, options: .regularExpression) != nil,
              let zip = URL(string: "\(base)/releases/download/\(tag)/pipden-\(v).zip"), let sig = URL(string: zip.absoluteString + ".sig2") else { throw Failure.none }
        return Release(version: v, page: page, zip: zip, sig: sig)
    }

    private static let session = URLSession(configuration: .ephemeral)   // no cookies, no cache on disk

    private static func get(_ url: String, head: Bool = false, timeout: Double = 30) async throws -> (Data, HTTPURLResponse) {
        guard let u = URL(string: url) else { throw Failure.network(url) }
        var req = URLRequest(url: u, timeoutInterval: timeout)
        req.setValue("pipden/\(current)", forHTTPHeaderField: "User-Agent")
        if head { req.httpMethod = "HEAD" }
        let data: Data, res: URLResponse
        do { (data, res) = try await session.data(for: req) } catch { throw Failure.network(error.localizedDescription) }
        guard let h = res as? HTTPURLResponse else { throw Failure.network(url) }
        if h.statusCode == 404 { throw Failure.none }
        guard (200..<300).contains(h.statusCode) else { throw Failure.network("HTTP \(h.statusCode)") }
        return (data, h)
    }

    static func isSigned(_ data: Data, _ sig: Data) -> Bool {
        guard let raw = Data(base64Encoded: publicKey), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let s = Data(base64Encoded: String(decoding: sig, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return key.isValidSignature(s, for: data)
    }

    /// Downloads and checks this version and puts it next to the running app, hidden, ready to trade places. Being in the same folder makes that a single step.
    func stage(beside app: URL = Bundle.main.bundleURL) async throws -> URL {
        let fm = FileManager.default, folder = app.deletingLastPathComponent(), staged = Release.staging(app)
        guard fm.isWritableFile(atPath: folder.path) else { throw Failure.folder(folder.path) }
        // The signature first: a release without one is never downloaded.
        let sig = try await Self.get(sig.absoluteString).0, zip = try await Self.get(zip.absoluteString, timeout: 600).0
        guard Self.isSigned(zip, sig) else { throw Failure.signature }

        let work = fm.temporaryDirectory.appendingPathComponent("pipden-update-\(UUID().uuidString)"), file = work.appendingPathComponent("u.zip"), out = work.appendingPathComponent("x")
        defer { try? fm.removeItem(at: work) }
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try zip.write(to: file)
        } catch { throw Failure.install(error.localizedDescription) }
        guard Self.run("/usr/bin/ditto", "-x", "-k", file.path, out.path) else { throw Failure.install("ditto") }
        let new = out.appendingPathComponent("pipden.app")
        let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
        guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else { throw Failure.bundle("bundle id") }
        guard info["CFBundleShortVersionString"] as? String == version else { throw Failure.bundle("version") }
        guard Self.run("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path) else { throw Failure.bundle("code signature") }
        if let need = info["LSMinimumSystemVersion"] as? String {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            if Self.isNewer(need, than: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)") { throw Failure.system(need) }
        }
        do {
            try? fm.removeItem(at: staged)
            try fm.moveItem(at: new, to: staged)
        } catch { throw Failure.install(error.localizedDescription) }
        return staged
    }

    static func staging(_ app: URL) -> URL { app.deletingLastPathComponent().appendingPathComponent(".pipden-update.app") }

    /// The two apps trade places in one step, so there is never a moment without an app. The old one is then at `staged`.
    static func swap(_ staged: URL, with app: URL = Bundle.main.bundleURL) -> Bool {
        let ok = renamex_np(staged.path, app.path, UInt32(RENAME_SWAP)) == 0
        if !ok { NSLog("pipden: swapping in the update failed: %s", strerror(errno)) }
        return ok
    }

    private static func run(_ exe: String, _ args: String...) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        (p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}

import AppKit
import ImageIO

/// One dot drawing. Each dot is one pixel of the image.
struct DotArt {
    let frames: [CGImage]
    let fps: Double

    private struct Grid: Decodable { var size: Int, palette: [String: String], frames: [[String]], fps: Double }

    /// A drawing bundled with the app (art/*.json).
    static func named(_ name: String) -> DotArt? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url),
              let g = try? JSONDecoder().decode(Grid.self, from: data) else { return nil }
        let colors = g.palette.compactMapValues { UInt32($0.dropFirst(), radix: 16) }
        return DotArt(frames: g.frames.compactMap { draw($0, g.size, colors) }, fps: g.fps)
    }

    /// A PNG with its frames side by side.
    static func strip(_ url: URL, _ w: Int, _ h: Int, fps: Double) -> DotArt? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width >= w, img.height >= h else { return nil }
        return DotArt(frames: (0..<min(32, img.width / w)).compactMap { img.cropping(to: CGRect(x: $0 * w, y: 0, width: w, height: h)) }, fps: fps)
    }

    static func draw(_ rows: [String], _ size: Int, _ colors: [String: UInt32]) -> CGImage? {
        var px = [UInt8](repeating: 0, count: size * size * 4)
        for (y, row) in rows.enumerated() where y < size {
            for (x, ch) in row.enumerated() where x < size {
                guard let c = colors[String(ch)] else { continue }
                let i = (y * size + x) * 4
                (px[i], px[i + 1], px[i + 2], px[i + 3]) = (UInt8(c >> 16 & 255), UInt8(c >> 8 & 255), UInt8(c & 255), 255)
            }
        }
        guard let data = CGDataProvider(data: Data(px) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// The character in the sidebar. Pip is bundled; the others are read from Dot Buddy on this Mac, never copied into the app or the repo.
@MainActor
struct Chara {
    enum Gesture: String, CaseIterable { case startle, wave }
    /// As Dot Buddy calls it, without "pack:".
    let id: String
    let name: String
    let art: [ClaudeState.Phase: DotArt]
    /// For a visitor. May be empty.
    var gestures: [Gesture: DotArt] = [:]
    /// Frame size and the middle of the feet (from the top left), in dots.
    let frame: CGSize, foot: CGPoint
    /// Fixed size of one dot, if any.
    var fixedDot: CGFloat?

    static let pipID = "pip"
    static let pip: Chara = {
        var art: [ClaudeState.Phase: DotArt] = [:]
        art[.running] = .named("pip-running")
        art[.ask] = .named("pip-ask")
        art[.idle] = .named("pip-idle")
        return Chara(id: pipID, name: "Pip", art: art, gestures: [.startle: "pip-startle", .wave: "pip-wave"].compactMapValues { DotArt.named($0) },
                     frame: CGSize(width: 15, height: 15), foot: CGPoint(x: 7.5, y: 15), fixedDot: 2)
    }()

    /// One dot is 1.5pt; larger drawings shrink to fit in 40.5pt. Only sizes that land on screen pixels are used.
    func dot(_ scale: CGFloat) -> CGFloat {
        if let fixedDot { return fixedDot }
        let step = 1 / max(1, scale), most = (40.5 / max(frame.width, frame.height) / step).rounded(.down) * step
        return max(step, min((1.5 / step).rounded(.down) * step, most))
    }

    // MARK: Dot Buddy characters

    struct Pack {
        let id: String, name: String
        fileprivate let dir: URL, info: Info
    }
    fileprivate struct Info: Decodable {
        var name: String?, names: [String: String]?, frame: [Int], fps: [String: Double]?, license: String?
    }
    private static let buddy = "io.github.doldoldol21.dot-buddy"

    /// The ones you can choose, besides Pip. From the user's folder, only packs that state a license.
    static func packs() -> [Pack] {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: buddy) else { return [] }
        let mine = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DotBuddy/charas")
        var out: [Pack] = []
        for (root, free) in [(app.appendingPathComponent("Contents/Resources/charas"), true), (mine, false)] {
            for id in ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted() where !id.hasPrefix(".") && id != pipID && !out.contains(where: { $0.id == id }) {
                let dir = root.appendingPathComponent(id)
                guard let data = try? Data(contentsOf: dir.appendingPathComponent("chara.json")), let info = try? JSONDecoder().decode(Info.self, from: data),
                      free || info.license.trimmedOrNil != nil, info.frame.count == 2, info.frame.allSatisfy({ (1...256).contains($0) }) else { continue }
                out.append(Pack(id: id, name: info.names?[Bundle.main.preferredLocalizations.first ?? "en"] ?? info.names?["en"] ?? info.name ?? id, dir: dir, info: info))
            }
        }
        return out
    }

    /// For testing: pretend this is what Dot Buddy has selected.
    static var fakeBuddyChoice: String?

    /// The drawing for a choice (nil means "Same as Dot Buddy"). Pip if it is missing or unreadable.
    static func pick(_ choice: String?) -> Chara {
        let id = choice ?? (fakeBuddyChoice ?? UserDefaults(suiteName: buddy)?.string(forKey: "chara")).map { $0.hasPrefix("pack:") ? String($0.dropFirst(5)) : $0 }
        guard let id, id != pipID, let p = packs().first(where: { $0.id == id }) else { return .pip }
        return load(p) ?? .pip
    }

    private static func load(_ p: Pack) -> Chara? {
        let w = p.info.frame[0], h = p.info.frame[1]
        func art(_ name: String) -> DotArt? {
            DotArt.strip(p.dir.appendingPathComponent(name + ".png"), w, h, fps: min(6, p.info.fps?[name] ?? p.info.fps?["default"] ?? 3))
        }
        let rest = art("idle")
        var all: [ClaudeState.Phase: DotArt] = [:]
        for (phase, name) in [(ClaudeState.Phase.ask, "ask"), (.running, "work"), (.idle, "sleep")] {
            guard let a = art(name) ?? rest else { return nil }
            all[phase] = a
        }
        guard let stand = (rest ?? all[.idle])?.frames.first, let box = opaque(stand) else { return nil }
        let gestures = Dictionary(uniqueKeysWithValues: Gesture.allCases.compactMap { g in art(g.rawValue).map { (g, $0) } })
        return Chara(id: p.id, name: p.name, art: all, gestures: gestures, frame: CGSize(width: w, height: h), foot: CGPoint(x: box.midX, y: box.maxY))
    }

    /// Bounds of the opaque pixels (from the top left).
    private static func opaque(_ img: CGImage) -> CGRect? {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue).map { $0.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h)) } != nil
        }
        guard drawn else { return nil }
        let on = (0..<w * h).filter { px[$0 * 4 + 3] > 0 }, xs = on.map { $0 % w }, ys = on.map { $0 / w }
        guard let l = xs.min(), let r = xs.max(), let t = ys.min(), let b = ys.max() else { return nil }
        return CGRect(x: l, y: t, width: r - l + 1, height: b - t + 1)
    }
}

/// One face: the character's state if there is a Claude, otherwise a prompt.
@MainActor
final class Face: NSView {
    private static let prompt: [Bool: CGImage] = {
        // The prompt from the app icon, doubled.
        let rows = ["", "", "..tt", "..tt", "....tt", "....tt", "......tt", "......tt", "....tt", "....tt", "..tt...tttttt", "..tt...tttttt"]
        var out: [Bool: CGImage] = [:]
        for dark in [true, false] {
            let c = Tokens.palette(dark: dark).accent2
            out[dark] = DotArt.draw(rows, 15, ["t": UInt32(c.r) << 16 | UInt32(c.g) << 8 | UInt32(c.b)])
        }
        return out
    }()

    private var art: DotArt?
    private var clock: Timer?
    private var beat = 0
    private var watcher: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        layer?.contentsGravity = .resize
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { paint() }

    /// nil shows the prompt.
    func show(_ a: DotArt?) {
        if art?.frames != a?.frames { (art, beat) = (a, 0) }
        paint()
        run()
    }

    private func paint() {
        layer?.contents = art.flatMap { $0.frames[safe: beat % max(1, $0.frames.count)] } ?? Self.prompt[effectiveAppearance.isDark]
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watcher.map(NotificationCenter.default.removeObserver)
        watcher = window.map { w in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.run() }
            }
        }
        run()
    }

    // When the sidebar is hidden or shown.
    override func viewDidHide() { super.viewDidHide(); run() }
    override func viewDidUnhide() { super.viewDidUnhide(); run() }

    /// Runs the clock only when there is something to animate and it is visible.
    private func run() {
        let fps = art.map { $0.frames.count > 1 ? $0.fps : 0 } ?? 0
        let on = fps > 0 && !isHiddenOrHasHiddenAncestor && window?.occlusionState.contains(.visible) == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard on else {
            clock?.invalidate()
            clock = nil
            return
        }
        if clock?.timeInterval == 1 / fps { return }
        clock?.invalidate()
        let t = Timer(timeInterval: 1 / fps, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return t.invalidate() }
                self.beat += 1
                self.paint()
            }
        }
        t.tolerance = 0.3 / fps
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    deinit { watcher.map(NotificationCenter.default.removeObserver) }
}

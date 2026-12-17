import AppKit

enum Clipboard {
    /// A test run uses a separate pasteboard and leaves the real clipboard alone.
    static let board = Env.test("PIPDEN_PASTEBOARD").map { NSPasteboard(name: .init($0)) } ?? .general

    static func write(_ text: String) {
        let pb = board
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    /// Files become paths ready for the shell, text stays text, and a bare image is saved as a PNG whose path is returned (Claude reads it as an image).
    static func read(_ pb: NSPasteboard = board) -> String? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.map { escape($0.path) }.joined(separator: " ")
        }
        if let s = pb.string(forType: .string) { return s }
        return saveImage(pb)
    }

    /// Puts a backslash before characters the shell treats specially. Claude also recognises image paths in this form.
    static func escape(_ path: String) -> String {
        // A control character in a file name would act as a key.
        if path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return "$'" + path.unicodeScalars.map { c in
                c.properties.generalCategory == .control ? String(format: "\\x%02x", c.value) : c == "'" || c == "\\" ? "\\\(c)" : String(c)
            }.joined() + "'"
        }
        var out = ""
        for ch in path {
            if "\\ ()[]{}<>\"'`!#$&;|*?~\t".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    private static func saveImage(_ pb: NSPasteboard) -> String? {
        let png: Data
        if let d = pb.data(forType: .png) {
            png = d
        } else if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff),
                  let d = rep.representation(using: .png, properties: [:]) {
            png = d
        } else {
            return nil
        }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pipden/paste")
        let name = "paste-\(Int(Date().timeIntervalSince1970 * 1000)).png"
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            try png.write(to: url)
            // Delete the ones older than a month. The name contains the creation time.
            let old = Date().timeIntervalSince1970 * 1000 - 30 * 86_400_000
            for f in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                if let t = Double(f.deletingPathExtension().lastPathComponent.dropFirst(6)), t < old { try? FileManager.default.removeItem(at: f) }
            }
            return escape(url.path)
        } catch {
            NSLog("pipden: failed to save image %@", error.localizedDescription)
            return nil
        }
    }
}

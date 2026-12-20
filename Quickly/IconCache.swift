import AppKit

/// App and settings icons, drawn once into small bitmaps and kept in memory,
/// so a result row never waits on the disk.
final class IconCache {
    static let shared = IconCache()


    private var images: [String: CGImage] = [:]
    private var requested = Set<String>()
    /// Called on the main thread when more icons are ready.
    var onUpdate: (() -> Void)?

    func image(for path: String) -> CGImage? { images[path] }

    /// Loads icons in the background, a batch at a time.
    func warm(_ paths: [String]) {
        let missing = paths.filter { requested.insert($0).inserted }
        guard !missing.isEmpty else { return }
        let started = CACurrentMediaTime()
        DispatchQueue.global(qos: .userInitiated).async {
            var batch: [String: CGImage] = [:]
            for path in missing {
                if let image = Self.render(path) { batch[path] = image }
                if batch.count == 32 {
                    let ready = batch
                    batch = [:]
                    DispatchQueue.main.async { IconCache.shared.add(ready) }
                }
            }
            let ready = batch
            DispatchQueue.main.async { IconCache.shared.add(ready) }
            #if DEBUG
            NSLog("Quickly: %d icons in %.0f ms", missing.count, (CACurrentMediaTime() - started) * 1000)
            #endif
        }
    }

    /// Forgets icons for files that changed (an app update can change one).
    func forget(_ paths: [String]) {
        for path in paths {
            images[path] = nil
            requested.remove(path)
        }
    }

    private func add(_ batch: [String: CGImage]) {
        guard !batch.isEmpty else { return }
        images.merge(batch) { _, new in new }
        onUpdate?()
    }

    private nonisolated static func render(_ path: String) -> CGImage? {
        // Home draws apps at up to 52 pt. Keep file search thumbnails
        // at the 32 pt row size so a large result set stays inexpensive.
        let app = path.hasSuffix(".app")
        let pixels = app ? 104 : 64
        let sourcePath = app ? URL(fileURLWithPath: path).resolvingSymlinksInPath().path : path
        let icon = NSWorkspace.shared.icon(forFile: sourcePath)
        var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        guard let source = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return context.makeImage()
    }
}

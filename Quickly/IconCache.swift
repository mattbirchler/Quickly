import AppKit

/// App and settings icons, drawn once into small bitmaps and kept in memory,
/// so a result row never waits on the disk.
final class IconCache {
    static let shared = IconCache()

    /// Rows draw icons at 28 points; this covers a 2x display.
    nonisolated static let pixels = 64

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
        let icon = NSWorkspace.shared.icon(forFile: path)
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

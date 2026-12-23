import AppKit
import IOSurface
import QuartzCore

/// Every emoji, drawn once onto one big sheet that the grid's layers all
/// point into.
///
/// Drawing emoji as text looks free, but AppKit only records the drawing and
/// does the real work when the frame is sent off, and the emoji font decodes
/// a compressed picture for every glyph, every time: about a third of a
/// millisecond each, 25 ms for a grid of 72, the size it was then. Small bitmaps drawn into a view
/// still cost 10 ms, because each is copied on its way to the window server.
/// A sheet the window server already holds costs nothing per keystroke: each
/// cell is a layer showing one square of it.
final class EmojiPictures {
    static let shared = EmojiPictures()

    nonisolated static let fontSize: CGFloat = 34
    /// The side of each emoji's square in points. The font draws 34 points;
    /// the extra point each side keeps neighbors on the sheet apart.
    nonisolated static let side: CGFloat = 36
    private nonisolated static let columns = 64

    /// What a layer needs to show one emoji.
    struct Picture {
        let contents: Any
        /// The part of `contents` to show, in unit coordinates.
        let rect: CGRect
    }

    private struct Sheet: @unchecked Sendable {
        let surface: IOSurface
        let places: [String: CGRect]
    }

    private var sheet: Sheet?
    /// Emoji that aren't on the sheet: asked for before it was ready, or in
    /// a skin tone chosen since.
    private var singles: [String: CGImage] = [:]
    private var larges: [String: CGImage] = [:]
    nonisolated static let largeSize: CGFloat = 42
    nonisolated static let largeSide: CGFloat = 46
    private var generation = 0
    private let scale: CGFloat
    /// Called on the main thread when a new sheet is ready.
    var onChange: (() -> Void)?

    init() {
        scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
    }

    func picture(for emoji: String) -> Picture? {
        if let sheet, let rect = sheet.places[emoji] { return Picture(contents: sheet.surface, rect: rect) }
        if let image = singles[emoji] { return Picture(contents: image, rect: CGRect(x: 0, y: 0, width: 1, height: 1)) }
        guard let image = Self.renderOne(emoji, scale: scale) else { return nil }
        singles[emoji] = image
        return Picture(contents: image, rect: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// The selected emoji, bigger, for the preview. Kept for a while, since
    /// arrowing back and forth asks for the same few.
    func large(_ emoji: String) -> CGImage? {
        if let image = larges[emoji] { return image }
        if larges.count >= 80 { larges.removeAll() }
        let image = Self.renderOne(emoji, size: Self.largeSize, side: Self.largeSide, scale: scale)
        larges[emoji] = image
        return image
    }

    /// Draws the sheet in the background and swaps it in when it's done.
    func prepare(_ emoji: [String]) {
        generation += 1
        let generation = generation, scale = scale
        let started = CACurrentMediaTime()
        DispatchQueue.global(qos: .utility).async {
            guard let sheet = Self.renderSheet(emoji, scale: scale) else { return }
            let seconds = CACurrentMediaTime() - started
            DispatchQueue.main.async {
                let pictures = EmojiPictures.shared
                guard pictures.generation == generation else { return }
                pictures.sheet = sheet
                pictures.singles = pictures.singles.filter { sheet.places[$0.key] == nil }
                pictures.onChange?()
                if DebugCommands.isInstalled {
                    DebugCommands.log(String(format: "emoji: sheet of %d in %.2f s, %d x %d pixels", emoji.count, seconds,
                                             sheet.surface.width, sheet.surface.height))
                }
            }
        }
    }

    private nonisolated static func line(_ emoji: String, size: CGFloat) -> CTLine {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, size, nil)
        return CTLineCreateWithAttributedString(NSAttributedString(
            string: emoji, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
    }

    /// Draws one emoji centered in a square whose bottom left corner is at
    /// `origin`. Centered by what's actually drawn, not by the font's line metrics.
    private nonisolated static func draw(_ emoji: String, size: CGFloat = fontSize, side: CGFloat = side, at origin: CGPoint, in context: CGContext) {
        let line = line(emoji, size: size)
        context.textPosition = .zero
        let bounds = CTLineGetImageBounds(line, context)
        context.textPosition = CGPoint(x: origin.x + ((side - bounds.width) / 2 - bounds.minX).rounded(),
                                       y: origin.y + ((side - bounds.height) / 2 - bounds.minY).rounded())
        CTLineDraw(line, context)
    }

    private nonisolated static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    private nonisolated static func renderOne(_ emoji: String, size: CGFloat = fontSize, side: CGFloat = side, scale: CGFloat) -> CGImage? {
        let pixels = Int((side * scale).rounded())
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmapInfo) else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(emoji, size: size, side: side, at: .zero, in: context)
        return context.makeImage()
    }

    private nonisolated static func renderSheet(_ emoji: [String], scale: CGFloat) -> Sheet? {
        let pixels = Int((side * scale).rounded())
        let rows = max(1, (emoji.count + columns - 1) / columns)
        let width = columns * pixels, height = rows * pixels
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        // An IOSurface is memory the window server can read directly, so
        // the sheet is never copied.
        guard let surface = IOSurface(properties: [
            .width: width, .height: height, .bytesPerElement: 4,
            .pixelFormat: 0x4247_5241 as UInt32, // 'BGRA'
        ]) else { return nil }
        if let description = sRGB.copyPropertyList() {
            surface.setAttachment(description, forKey: "IOSurfaceColorSpace")
        }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let context = CGContext(data: surface.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: surface.bytesPerRow, space: sRGB, bitmapInfo: bitmapInfo) else { return nil }
        context.scaleBy(x: scale, y: scale)
        var places: [String: CGRect] = [:]
        places.reserveCapacity(emoji.count)
        for (position, character) in emoji.enumerated() {
            let column = position % columns, row = position / columns
            // Rows count from the bottom, both here and in a layer's
            // `contentsRect`.
            draw(character, at: CGPoint(x: CGFloat(column) * side, y: CGFloat(row) * side), in: context)
            places[character] = CGRect(x: CGFloat(column) / CGFloat(columns), y: CGFloat(row) / CGFloat(rows),
                                       width: 1 / CGFloat(columns), height: 1 / CGFloat(rows))
        }
        return Sheet(surface: surface, places: places)
    }
}

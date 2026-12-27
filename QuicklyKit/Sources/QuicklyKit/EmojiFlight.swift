import CoreGraphics
import Foundation

/// The path a picked emoji takes from the grid to the text it's pasted
/// into. Everything is in screen points with y going up.
public struct EmojiFlight: Equatable, Sendable {
    /// The middle of the emoji where it comes to rest.
    public let end: CGPoint
    /// What the path bends toward, so it's thrown rather than dragged.
    public let bend: CGPoint
    /// The size of the pasted emoji, in points.
    public let size: CGFloat
    public let duration: Double

    /// - Parameter caret: the insertion point, as tall as its line.
    public init(from start: CGPoint, to caret: CGRect) {
        // An emoji is close to square and about as wide as its line is tall.
        size = min(max(caret.height, 12), 60)
        end = CGPoint(x: caret.minX + size / 2, y: caret.midY)
        let distance = hypot(end.x - start.x, end.y - start.y)
        bend = CGPoint(x: (start.x + end.x) / 2, y: max(start.y, end.y) + min(distance * 0.12, 50))
        duration = min(0.24 + distance / 6000, 0.4)
    }

    /// Whether a rectangle an app gave for its insertion point can be one.
    /// Apps that don't know answer with an empty rectangle, a corner of the
    /// screen, or the whole field, and a caret can be scrolled out of sight.
    public static func isCaret(_ rect: CGRect, in field: CGRect?, window: CGRect?) -> Bool {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite,
              (6...160).contains(rect.height), rect.width <= rect.height * 2 else { return false }
        let point = CGPoint(x: rect.minX, y: rect.midY)
        // A caret can sit a few points outside the text's own box.
        return [field, window].allSatisfy { $0?.insetBy(dx: -8, dy: -8).contains(point) ?? true }
    }
}

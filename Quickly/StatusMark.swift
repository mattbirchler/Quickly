import AppKit
import QuicklyKit

/// The two paths from AppIcon.icon at menu bar scale, with a small knockout
/// separating the pointer from the ring in monochrome. The ring changes with
/// what Quickly is doing. See `StatusLight` for what each part means.
enum StatusMark {
    /// Eighth turns of the building ring, one for each tick of the clock.
    static let steps = 8
    private static let center = CGPoint(x: 474, y: 474)
    private static let top = -CGFloat.pi / 2

    static func image(size: CGFloat, light: StatusLight = StatusLight(), step: Int = 0) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: rect.width / 750, y: rect.height / 750)
            context.translateBy(x: -148, y: -148)
            context.setFillColor(NSColor.black.cgColor)
            if light.ring == .broken {
                // Leaves room at the top for the piece that came loose.
                context.translateBy(x: 898, y: 898)
                context.scaleBy(x: 0.94, y: 0.94)
                context.translateBy(x: -898, y: -898)
            }
            drawRing(light, step: step, in: context)
            if light.showsPointer { drawPointer(in: context) }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = light.label
        return image
    }

    private static func drawRing(_ light: StatusLight, step: Int, in context: CGContext) {
        func arc(from start: CGFloat, length: CGFloat, radius: CGFloat = 242, width: CGFloat = 146, alpha: CGFloat = 1, shift: CGSize = .zero) {
            context.setStrokeColor(NSColor.black.withAlphaComponent(alpha).cgColor)
            context.setLineWidth(width)
            context.addArc(center: CGPoint(x: center.x + shift.width, y: center.y + shift.height), radius: radius,
                           startAngle: start, endAngle: start + length, clockwise: false)
            context.strokePath()
        }
        let full = CGFloat.pi * 2
        switch light.ring {
        case .ready:
            if light.needsYou { arc(from: 0, length: full, radius: 282, width: 66) } else { arc(from: 0, length: full) }
        case .building:
            // Two strokes that meet rather than overlap, so the dim part
            // stays one even gray.
            let start = top + full * CGFloat(step % steps) / CGFloat(steps)
            arc(from: start, length: full / 3)
            arc(from: start + full / 3, length: full * 2 / 3, alpha: 0.32)
        case .counting(let left):
            // Empties clockwise from the top, like a kitchen timer.
            let gone = full * CGFloat(1 - left)
            if gone > 0 { arc(from: top, length: gone, alpha: 0.32) }
            if left > 0 { arc(from: top + gone, length: full - gone) }
        case .listening:
            // Upright bars, since a circle of them is the system's spinner.
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(72)
            context.setLineCap(.round)
            for (bar, height) in [CGFloat(150), 420, 270, 540, 210].enumerated() {
                let x = center.x + CGFloat(bar - 2) * 132
                context.move(to: CGPoint(x: x, y: center.y - height / 2))
                context.addLine(to: CGPoint(x: x, y: center.y + height / 2))
            }
            context.strokePath()
            context.setLineCap(.butt)
        case .broken:
            arc(from: top + 0.62, length: full - 1.6)
            arc(from: top - 0.68, length: 1, shift: CGSize(width: -14, height: -48))
        }
    }

    private static func drawPointer(in context: CGContext) {
        let pointer = CGMutablePath()
        pointer.move(to: CGPoint(x: 417, y: 476))
        pointer.addCurve(to: CGPoint(x: 476, y: 417), control1: CGPoint(x: 395, y: 421), control2: CGPoint(x: 421, y: 395))
        pointer.addLine(to: CGPoint(x: 850, y: 567))
        pointer.addCurve(to: CGPoint(x: 846, y: 648), control1: CGPoint(x: 902, y: 588), control2: CGPoint(x: 899, y: 634))
        pointer.addLine(to: CGPoint(x: 752, y: 674))
        pointer.addQuadCurve(to: CGPoint(x: 674, y: 752), control: CGPoint(x: 691, y: 691))
        pointer.addLine(to: CGPoint(x: 648, y: 846))
        pointer.addCurve(to: CGPoint(x: 567, y: 850), control1: CGPoint(x: 634, y: 899), control2: CGPoint(x: 588, y: 902))
        pointer.closeSubpath()
        context.addPath(pointer)
        context.setBlendMode(.clear)
        context.setLineWidth(94)
        context.strokePath()
        context.setBlendMode(.normal)
        context.addPath(pointer)
        context.fillPath()
    }
}

import AppKit
import QuartzCore

/// The light around something that's waiting on Claude. It leaves the icon,
/// grows both ways around the border, slower the longer it takes, and closes
/// on the far side when the answer is in.
///
/// Nobody knows how long that is, so the line never gets all the way round on
/// its own. It's the light around Workbench's message box while an agent
/// starts. Core Animation plays it, so the app does no work per frame.
final class WaitingLight: NSView {
    private static let closing = 0.36
    private static let afterglow = 0.6
    /// The growth is worked out this far ahead. After that the line rests.
    private static let longest = 14.0

    private let cornerRadius: CGFloat
    private var started: CFTimeInterval = 0
    private var closed: CFTimeInterval?

    /// - Parameter frame: the border it runs around.
    init(frame: NSRect, cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func start() {
        started = CACurrentMediaTime()
        build()
    }

    /// Closes the line, lets the border glow a moment, and is done.
    func close(completion: @escaping () -> Void) {
        guard closed == nil else { return }
        closed = CACurrentMediaTime()
        build()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closing + Self.afterglow, execute: completion)
    }

    /// The accent, or amber when that's a gray: a light has to look lit.
    private var color: NSColor {
        var color = NSColor.systemOrange
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if let accent = QuicklyStyle.highlight.usingColorSpace(.sRGB), accent.saturationComponent > 0.2 {
                color = accent
            } else {
                color = isDark ? NSColor(srgbRed: 1, green: 0.79, blue: 0.36, alpha: 1) : NSColor(srgbRed: 0.93, green: 0.56, blue: 0.08, alpha: 1)
            }
        }
        return color
    }

    /// How much of the way round the line is, `time` seconds in.
    private static func growth(at time: Double) -> Double { 0.86 * (1 - exp(-max(0, time) / 1.9)) }

    private func build() {
        guard let layer, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        let line = ring()
        for (width, alpha) in [(11.0, 0.05), (8.0, 0.07), (5.0, 0.12), (2.0, 0.85)] {
            let stroke = stroke(line, width: width, alpha: alpha)
            stroke.strokeStart = 0.5
            stroke.strokeEnd = 0.5
            layer.addSublayer(stroke)
            // Both ends leave the middle of the path at once.
            for (key, way) in [("strokeStart", -0.5), ("strokeEnd", 0.5)] {
                if let closed {
                    let reached = Self.growth(at: closed - started)
                    play(key, on: stroke, from: closed, lasting: Self.closing) { 0.5 + way * (reached + (1 - reached) * $0 * $0) }
                } else {
                    play(key, on: stroke, from: started, lasting: Self.longest, steps: 300) { 0.5 + way * Self.growth(at: $0 * Self.longest) }
                }
            }
            fade(stroke, whileClosing: 1)
        }
        if closed != nil {
            // The whole border lights up as the ends meet, then fades.
            for (width, alpha) in [(14.0, 0.09), (7.0, 0.18), (2.0, 0.4)] {
                let stroke = stroke(line, width: width, alpha: alpha)
                layer.addSublayer(stroke)
                fade(stroke, whileClosing: 0)
            }
        }
        CATransaction.commit()
    }

    /// The border, all the way round from the middle of the trailing edge.
    /// The middle of the path is the middle of the leading edge.
    private func ring() -> CGPath {
        let box = bounds.insetBy(dx: 1, dy: 1)
        let radius = min(cornerRadius - 1, box.height / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: box.maxX, y: box.midY))
        let corners = [CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)]
        let after = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.maxX, y: box.midY)]
        for (corner, next) in zip(corners, after) { path.addArc(tangent1End: corner, tangent2End: next, radius: radius) }
        path.addLine(to: CGPoint(x: box.maxX, y: box.midY))
        return path
    }

    private func stroke(_ path: CGPath, width: CGFloat, alpha: CGFloat) -> CAShapeLayer {
        let stroke = CAShapeLayer()
        stroke.frame = bounds
        stroke.path = path
        stroke.fillColor = nil
        stroke.strokeColor = color.withAlphaComponent(alpha).cgColor
        stroke.lineWidth = width
        stroke.lineCap = .round
        stroke.contentsScale = window?.backingScaleFactor ?? 2
        return stroke
    }

    private func fade(_ layer: CALayer, whileClosing: Double) {
        guard let closed else { return }
        let whole = Self.closing + Self.afterglow
        play("opacity", on: layer, from: closed, lasting: whole) { part in
            let after = part * whole - Self.closing
            if after < 0 { return whileClosing }
            let gone = min(1, after / Self.afterglow)
            return (1 - gone) * (1 - gone)
        }
    }

    private func play(_ key: String, on layer: CALayer, from begin: CFTimeInterval, lasting duration: Double,
                      steps: Int = 60, _ value: (Double) -> Double) {
        let motion = CAKeyframeAnimation(keyPath: key)
        motion.values = (0...steps).map { value(Double($0) / Double(steps)) }
        motion.duration = duration
        motion.beginTime = begin
        motion.fillMode = .both
        motion.isRemovedOnCompletion = false
        layer.add(motion, forKey: key)
    }
}

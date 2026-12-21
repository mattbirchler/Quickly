import AppKit
import QuicklyKit

/// The two paths from AppIcon.icon, with a small knockout separating the
/// pointer from the ring in monochrome. The ring changes with what Quickly
/// is doing. See `StatusLight` for what each part means.
enum StatusMark {
    /// Eighth turns of the building ring, one for each tick of the menu bar's clock.
    static let steps = 8
    static let stillLevels: [CGFloat] = [0.1, 0.72, 0.36, 1, 0.24]
    private static let center = CGPoint(x: 474, y: 474)
    private static let top = -CGFloat.pi / 2

    static func image(size: CGFloat, light: StatusLight = StatusLight(), step: Int = 0) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw([(light, 1)], pointer: light.showsPointer ? 1 : 0, turn: CGFloat(step % steps) / CGFloat(steps),
                 color: .black, rect: rect, in: context)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = light.label
        return image
    }

    /// Draws in a flipped context. More than one ring means one is fading
    /// into the next. `pointer` is its size, growing out of the ring's
    /// center, and `turn` is how far around the building ring has gone.
    static func draw(_ rings: [(light: StatusLight, alpha: CGFloat)], pointer: CGFloat, turn: CGFloat = 0, levels: [CGFloat] = stillLevels,
                     color: NSColor, rect: CGRect, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        // The knockout should cut the ring, never what's behind the logo.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 750, y: rect.height / 750)
        context.translateBy(x: -148, y: -148)
        if let last = rings.last, last.light.ring == .broken {
            // Leaves room at the top for the piece that came loose.
            context.translateBy(x: 898, y: 898)
            context.scaleBy(x: 0.94, y: 0.94)
            context.translateBy(x: -898, y: -898)
        }
        for ring in rings where ring.alpha > 0 {
            context.saveGState()
            context.setAlpha(ring.alpha)
            drawRing(ring.light, turn: turn, levels: levels, color: color, in: context)
            context.restoreGState()
        }
        if pointer > 0.02 { drawPointer(scale: pointer, color: color, in: context) }
    }

    private static func drawRing(_ light: StatusLight, turn: CGFloat, levels: [CGFloat], color: NSColor, in context: CGContext) {
        func arc(from start: CGFloat, length: CGFloat, radius: CGFloat = 242, width: CGFloat = 146, alpha: CGFloat = 1, shift: CGSize = .zero) {
            context.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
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
            let start = top + full * turn
            arc(from: start, length: full / 3)
            arc(from: start + full / 3, length: full * 2 / 3, alpha: 0.32)
        case .counting(let left):
            // Empties clockwise from the top, like a kitchen timer.
            let gone = full * CGFloat(1 - left)
            if gone > 0 { arc(from: top, length: gone, alpha: 0.32) }
            if left > 0 { arc(from: top + gone, length: full - gone) }
        case .listening:
            // Upright bars, since a circle of them is the system's spinner.
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(72)
            context.setLineCap(.round)
            for (bar, level) in levels.enumerated() {
                let x = center.x + (CGFloat(bar) - CGFloat(levels.count - 1) / 2) * 132
                let height = 110 + 430 * min(1, max(0, level))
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

    private static func drawPointer(scale: CGFloat, color: NSColor, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -center.x, y: -center.y)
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
        context.setFillColor(color.cgColor)
        context.addPath(pointer)
        context.fillPath()
    }
}

/// The launcher's logo. It says what the menu bar icon says, with room to
/// move: the building ring turns smoothly, the pointer tucks into the ring
/// and springs back, and the sound bars follow the microphone. Color
/// flows through it the whole time the launcher is open, at its own pace:
/// typing never changes it. With Reduce Motion on, or no Metal, it's one flat
/// color and draws only when something changes.
final class StatusMarkView: NSView {
    /// Space around the logo for the pointer and sparkles to overshoot into.
    static let margin: CGFloat = 4
    private static let turnTime = 2.4
    private static let fadeTime = 0.18
    /// How long the flat logo takes to fill with color.
    private static let shimmerFadeTime = 0.6

    var color = NSColor.labelColor {
        didSet {
            needsDisplay = true
            updateShimmerColor()
        }
    }
    private(set) var light = StatusLight()
    private var previous: StatusLight?
    private var fade: CGFloat = 1
    private var pointer: CGFloat = 1
    private var velocity: CGFloat = 0
    private var turn: CGFloat = 0
    private var levels = StatusMark.stillLevels
    private var heard: [CGFloat] = [0, 0, 0]
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var shimmer: StatusShimmer?
    private var shimmerTime = 0.0
    private var shimmerAmount: CGFloat = 0
    /// Only the plain logo sparkles: the other states are saying something.
    private var sparkles: CGFloat = 0
    /// The shimmer draws the whole logo, so while it shows, the view doesn't.
    private var isShimmering = false
    private var needsStencil = true

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        // Made at launch, so opening the launcher never waits for it.
        Task { [weak self] in
            guard let engine = await StatusShimmer.Engine.make(), let self else { return }
            let shimmer = StatusShimmer(engine: engine)
            self.shimmer = shimmer
            layer?.addSublayer(shimmer.layer)
            fitShimmer()
            updateShimmerColor()
            if window?.isVisible == true, !isStill { start() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private var target: CGFloat { light.showsPointer ? 1 : 0 }
    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// The logo's shape is changing, which needs the display's full frame rate.
    private var isMoving: Bool { light.ring == .building || fade < 1 || pointer != target }

    func show(_ next: StatusLight) {
        guard next != light else { return }
        let sameRing = switch (light.ring, next.ring) {
        case (.counting, .counting): true
        case (.ready, .ready): light.needsYou == next.needsYou
        default: light.ring == next.ring
        }
        if !sameRing {
            previous = light
            fade = 0
        }
        if next.ring == .listening, light.ring != .listening {
            heard = [0, 0, 0]
            levels = isStill ? StatusMark.stillLevels : [0, 0, 0, 0, 0]
        }
        light = next
        needsStencil = true
        toolTip = next.label
        needsDisplay = true
        if window?.isVisible == true, !isStill { start() } else { settle() }
    }

    /// The launcher is opening: begin from where things stand now, not
    /// partway through a change nobody saw.
    func open() {
        stop()
        settle()
        if isMoving || shimmer != nil, !isStill { start() }
    }

    /// The newest sound is the middle bar, and older ones move outward.
    func hear(_ level: Float) {
        guard light.ring == .listening else { return }
        heard = [CGFloat(level)] + heard.dropLast()
        levels = [heard[2], heard[1], heard[0], heard[1], heard[2]]
        needsStencil = true
        needsDisplay = true
    }

    func stop() {
        link?.invalidate()
        link = nil
        shimmer?.layer.isHidden = true
        shimmerAmount = 0
        sparkles = 0
        isShimmering = false
        needsDisplay = true
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        fitShimmer()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fitShimmer()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateShimmerColor()
    }

    private func fitShimmer() {
        shimmer?.fit(bounds, scale: window?.backingScaleFactor ?? 2)
        needsStencil = true
    }

    private func updateShimmerColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance { shimmer?.setAccent(color) }
    }

    private func settle() {
        previous = nil
        fade = 1
        pointer = target
        velocity = 0
        needsStencil = true
        needsDisplay = true
    }

    private func start() {
        guard link == nil else { return }
        lastFrame = 0
        let link = displayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard window?.isVisible == true, !isStill else {
            stop()
            return settle()
        }
        let elapsed = lastFrame == 0 ? 1 / 60 : min(0.05, link.timestamp - lastFrame)
        lastFrame = link.timestamp
        if isMoving { needsStencil = true }
        fade = min(1, fade + elapsed / Self.fadeTime)
        if fade == 1 { previous = nil }
        turn = (turn + elapsed / Self.turnTime).truncatingRemainder(dividingBy: 1)
        // Small steps keep the spring steady when a frame is late.
        for _ in 0..<4 {
            velocity += (520 * (target - pointer) - 29 * velocity) * elapsed / 4
            pointer = max(0, pointer + velocity * elapsed / 4)
        }
        if abs(target - pointer) < 0.004, abs(velocity) < 0.05 {
            pointer = target
            velocity = 0
        }
        guard let shimmer else {
            needsDisplay = true
            if !isMoving { stop() }
            return
        }
        // The flow is slow enough to look smooth at half the usual rate,
        // and it runs the whole time the launcher is open.
        let range = isMoving ? CAFrameRateRange.default : CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        if link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }
        shimmerTime += elapsed
        if isShimmering { shimmerAmount = min(1, shimmerAmount + elapsed / Self.shimmerFadeTime) }
        let sparkling = isShimmering && light == StatusLight()
        sparkles = min(shimmerAmount, max(0, sparkles + (sparkling ? elapsed / Self.shimmerFadeTime : -elapsed / Self.fadeTime)))
        if needsStencil {
            shimmer.cut { drawMark(in: $0) }
            needsStencil = false
        }
        // Strong shading would blur the light and dim parts of a busy ring.
        let amount = shimmerAmount * 0.35 + sparkles * 0.65
        guard shimmer.render(time: shimmerTime, amount: amount, sparkles: sparkles) else {
            needsDisplay = !isShimmering
            return
        }
        if !isShimmering {
            // The first frame matches the flat logo, so the swap can't be seen.
            shimmer.layer.isHidden = false
            isShimmering = true
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !isShimmering, let context = NSGraphicsContext.current?.cgContext else { return }
        drawMark(in: context)
    }

    private func drawMark(in context: CGContext) {
        var rings: [(light: StatusLight, alpha: CGFloat)] = []
        if let previous { rings.append((previous, 1 - fade)) }
        rings.append((light, fade))
        StatusMark.draw(rings, pointer: pointer, turn: turn, levels: levels, color: color,
                        rect: bounds.insetBy(dx: Self.margin, dy: Self.margin), in: context)
    }
}

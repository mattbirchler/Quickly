import AppKit
import QuartzCore

/// A short-lived, non-key drawing surface for the space between two native
/// windows. Neither the text editor nor SwiftUI is resized on every frame.
final class SettingsTransition {
    struct Origin {
        let frame: NSRect
        let image: CGImage
    }

    static func snapshot(_ view: NSView) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        guard !view.bounds.isEmpty, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.cgImage
    }

    private let overlay: NSPanel
    private let surface = CAGradientLayer()
    private let clip = CALayer()
    private let source = CALayer()
    private weak var destination: NSWindow?
    private var finished = false

    init(from origin: Origin, to window: NSWindow) {
        destination = window
        let region = origin.frame.union(window.frame).insetBy(dx: -LauncherController.margin, dy: -LauncherController.margin)
        overlay = NSPanel(contentRect: region, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.hidesOnDeactivate = false
        overlay.animationBehavior = .none
        overlay.isReleasedWhenClosed = false
        overlay.level = .popUpMenu
        overlay.collectionBehavior = [.transient, .fullScreenAuxiliary, .moveToActiveSpace]
        let view = NSView(frame: NSRect(origin: .zero, size: region.size))
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        overlay.contentView = view
        let start = origin.frame.offsetBy(dx: -region.minX, dy: -region.minY)
        surface.frame = start
        surface.cornerRadius = QuicklyStyle.launcherRadius
        let base = QuicklyStyle.surface
        surface.backgroundColor = base.cgColor
        surface.startPoint = CGPoint(x: 0, y: 1)
        surface.endPoint = CGPoint(x: 1, y: 0)
        surface.colors = [0.062, 0.008, 0.032].map {
            (base.blended(withFraction: $0, of: QuicklyStyle.text) ?? base).cgColor
        }
        surface.shadowColor = NSColor.black.cgColor
        surface.shadowOpacity = 0.30
        surface.shadowRadius = 26
        surface.shadowOffset = CGSize(width: 0, height: -12)
        clip.frame = surface.bounds
        clip.masksToBounds = true
        clip.cornerRadius = surface.cornerRadius
        clip.borderWidth = 1
        clip.borderColor = QuicklyStyle.text.withAlphaComponent(0.14).cgColor
        source.frame = clip.bounds
        source.contents = origin.image
        clip.addSublayer(source)
        surface.addSublayer(clip)
        view.layer?.addSublayer(surface)
        overlay.orderFrontRegardless()
        overlay.displayIfNeeded()
    }

    func present() {
        guard let window = destination else { return finish() }
        window.alphaValue = 0
        window.showInFront()
        // Let SwiftUI apply the Home or Themes deep link before capturing.
        DispatchQueue.main.async { [weak self] in self?.expand() }
    }

    private func expand() {
        guard !finished, let window = destination, window.isVisible, let view = window.contentView,
              let image = Self.snapshot(view) else { return finish() }
        let end = window.frame.offsetBy(dx: -overlay.frame.minX, dy: -overlay.frame.minY)
        let start = surface.bounds
        let target = CALayer()
        target.contents = image
        target.frame = NSRect(origin: .zero, size: end.size)
        // Keep both images at native resolution while the rounded clip opens.
        // Anchoring at the center keeps labels stable even on a small display.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            DispatchQueue.main.async { self?.finish() }
        }
        let startPosition = surface.position
        let radius = surface.cornerRadius
        surface.frame = end
        clip.frame = surface.bounds
        surface.cornerRadius = 17
        clip.cornerRadius = 17
        source.position = CGPoint(x: surface.bounds.midX, y: surface.bounds.midY)
        source.opacity = 0
        clip.addSublayer(target)
        // The title bar buttons are outside the hosting view.
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(kind), !button.isHidden,
                  let image = Self.snapshot(button) else { continue }
            let control = CALayer()
            control.contents = image
            control.frame = button.convert(button.bounds, to: nil)
            target.addSublayer(control)
        }
        let duration = 0.27
        let curve = CAMediaTimingFunction(controlPoints: 0.2, 0.82, 0.25, 1)
        func animate(_ layer: CALayer, _ key: String, _ from: Any, _ to: Any) {
            let motion = CABasicAnimation(keyPath: key)
            motion.fromValue = from
            motion.toValue = to
            motion.duration = duration
            motion.timingFunction = curve
            layer.add(motion, forKey: key)
        }
        animate(surface, "position", startPosition, surface.position)
        for layer in [surface, clip] {
            animate(layer, "bounds", start, surface.bounds)
            animate(layer, "cornerRadius", radius, layer.cornerRadius)
        }
        animate(clip, "position", CGPoint(x: start.midX, y: start.midY), clip.position)
        for layer in [source, target] {
            animate(layer, "position", CGPoint(x: start.midX, y: start.midY), layer.position)
        }
        let dissolve = CABasicAnimation(keyPath: "opacity")
        dissolve.fromValue = 1
        dissolve.toValue = 0
        dissolve.duration = 0.105
        source.add(dissolve, forKey: "depart")
        let reveal = CAKeyframeAnimation(keyPath: "opacity")
        reveal.values = [0, 0, 1, 1]
        reveal.keyTimes = [0, 0.15, 0.78, 1]
        reveal.duration = duration
        target.add(reveal, forKey: "reveal")
        CATransaction.commit()
    }

    func finish() {
        guard !finished else { return }
        finished = true
        destination?.alphaValue = 1
        overlay.close()
        source.contents = nil
        clip.sublayers = nil
        overlay.contentView = nil
    }
}

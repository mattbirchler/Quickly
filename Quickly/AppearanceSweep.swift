import AppKit
import QuartzCore

/// Plays when Settings changes its look: a picture of the old one stays on
/// top, and a circle with a glowing rim opens in it onto the new one. Light
/// comes up from the bottom like a sunrise, and dark comes down from the top.
///
/// Workbench does the same. Core Animation runs it, so it stays smooth while
/// SwiftUI redraws what's underneath.
enum AppearanceSweep {
    /// How far through the gradient the circle's edge ends up, leaving room
    /// past it for the soft edge.
    private static let end = 0.91
    private static let softness = 0.075
    private static let duration = 0.9

    /// Makes a change that may give the window new colors, and sweeps to
    /// them if it does.
    static func around(_ window: NSWindow?, change: () -> Void) {
        guard let window, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let frame = window.contentView?.superview else { return change() }
        // The look before, as numbers: the colors themselves are dynamic.
        let before = Look(window)
        guard let picture = SettingsTransition.snapshot(frame) else { return change() }
        change()
        let after = Look(window)
        guard before != after else { return }
        frame.subviews.compactMap { $0 as? Cover }.forEach { $0.removeFromSuperview() }
        let cover = Cover(frame: frame.bounds, picture: picture, look: after)
        frame.addSubview(cover, positioned: .above, relativeTo: nil)
        cover.play()
    }

    private struct Look: Equatable {
        let isDark: Bool
        let background, accent: NSColor?

        init(_ window: NSWindow) {
            let appearance = window.effectiveAppearance
            isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            var background: NSColor?, accent: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                background = QuicklyStyle.surface.usingColorSpace(.sRGB)
                accent = QuicklyStyle.highlight.usingColorSpace(.sRGB)
            }
            self.background = background
            self.accent = accent
        }

        /// The rim, inside and out: the theme's accent, or when that's a gray,
        /// gold for a sunrise and violet for nightfall.
        var rim: (inner: NSColor, outer: NSColor) {
            if let accent, accent.saturationComponent > 0.2 {
                return (accent.withAlphaComponent(0.6), (accent.blended(withFraction: 0.25, of: .white) ?? accent).withAlphaComponent(0.8))
            }
            return isDark
                ? (NSColor(srgbRed: 0.36, green: 0.30, blue: 0.95, alpha: 0.65), NSColor(srgbRed: 0.72, green: 0.52, blue: 1, alpha: 0.75))
                : (NSColor(srgbRed: 1, green: 0.80, blue: 0.36, alpha: 0.80), NSColor(srgbRed: 1, green: 0.50, blue: 0.32, alpha: 0.70))
        }
    }

    private final class Cover: NSView {
        private let mask = CAGradientLayer()
        private let rim = CAGradientLayer()

        init(frame: NSRect, picture: CGImage, look: Look) {
            super.init(frame: frame)
            wantsLayer = true
            setAccessibilityElement(false)
            guard let layer else { return }
            layer.masksToBounds = true
            let old = CALayer()
            old.frame = bounds
            old.contents = picture
            // Past every corner by the time it's done.
            let outside = bounds.height * 0.12
            let center = CGPoint(x: bounds.midX, y: look.isDark ? bounds.height + outside : -outside)
            let radius = hypot(bounds.width / 2, bounds.height + outside) / AppearanceSweep.end
            for gradient in [mask, rim] {
                gradient.type = .radial
                gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
                gradient.endPoint = CGPoint(x: 1, y: 1)
                gradient.frame = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            }
            mask.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.black.cgColor]
            let (inner, outer) = look.rim
            rim.colors = [inner.withAlphaComponent(0).cgColor, inner.cgColor, outer.cgColor, outer.withAlphaComponent(0).cgColor]
            old.mask = mask
            layer.addSublayer(old)
            layer.addSublayer(rim)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        // Clicks go to the window underneath.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        // The picture wouldn't fit any more.
        override func resize(withOldSuperviewSize oldSize: NSSize) { isHidden = true }

        func play() {
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated { self?.removeFromSuperview() }
            }
            animate(mask) { [0, $0, $0 + AppearanceSweep.softness] }
            animate(rim) {
                [max(0, $0 - AppearanceSweep.softness), $0 + AppearanceSweep.softness * 0.35, $0 + AppearanceSweep.softness * 0.6, $0 + AppearanceSweep.softness]
            }
            CATransaction.commit()
        }

        private func animate(_ gradient: CAGradientLayer, _ stops: (Double) -> [Double]) {
            let motion = CABasicAnimation(keyPath: "locations")
            motion.fromValue = stops(0)
            motion.toValue = stops(AppearanceSweep.end)
            motion.duration = AppearanceSweep.duration
            motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.35, 1)
            gradient.locations = stops(AppearanceSweep.end).map { NSNumber(value: $0) }
            gradient.add(motion, forKey: "sweep")
        }
    }
}

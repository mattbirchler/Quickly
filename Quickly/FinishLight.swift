import AppKit
import QuartzCore

/// One band of light across something that just finished: a toast for a
/// command that worked, or a skill that's ready to review. Failures never get
/// it, so the light always means good news.
///
/// On a display that can go past white, a second band brighter than white
/// goes over the first. Everything comes out as soon as it ends, so nothing
/// keeps the display in HDR.
final class FinishLight: NSView {
    private static let color = NSColor(srgbRed: 0.2, green: 0.75, blue: 0.4, alpha: 1)
    private static let flashDuration = 1.2
    private static let sweepDuration = 0.9

    /// Plays over `frame` in `view`, once.
    static func play(over frame: NSRect, in view: NSView, cornerRadius: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, frame.width > 0, frame.height > 0 else { return }
        let light = FinishLight(frame: frame)
        light.wantsLayer = true
        light.setAccessibilityElement(false)
        light.layer?.cornerRadius = cornerRadius
        light.layer?.cornerCurve = .continuous
        light.layer?.masksToBounds = true
        view.addSubview(light)
        light.play(isHDR: (view.window?.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func play(isHDR: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        }
        add(Self.color.cgColor, flash: 0.2, band: 0.42, isHDR: false)
        if isHDR { add(NSColor(red: 0.2, green: 0.75, blue: 0.4, alpha: 1, exposure: 2).cgColor, flash: 0.22, band: 0.5, isHDR: true) }
        CATransaction.commit()
    }

    private func add(_ color: CGColor, flash strength: Double, band brightness: Float, isHDR: Bool) {
        let flash = CALayer()
        flash.frame = bounds
        flash.backgroundColor = color
        flash.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = strength
        fade.toValue = 0
        fade.duration = Self.flashDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flash.add(fade, forKey: "fade")

        // Half as wide as the whole, soft at both ends. A solid color behind
        // a gradient mask, because gradients don't come out in HDR.
        let width = max(60, bounds.width * 0.5)
        let band = CALayer()
        band.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        band.backgroundColor = color
        band.opacity = brightness
        let soft = CAGradientLayer()
        soft.frame = band.bounds
        soft.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        soft.startPoint = CGPoint(x: 0, y: 0.5)
        soft.endPoint = CGPoint(x: 1, y: 0.5)
        band.mask = soft
        band.position = CGPoint(x: bounds.width + width / 2, y: bounds.midY)
        let cross = CABasicAnimation(keyPath: "position.x")
        cross.fromValue = -width / 2
        cross.toValue = bounds.width + width / 2
        cross.duration = Self.sweepDuration
        cross.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        band.add(cross, forKey: "cross")
        for piece in [flash, band] {
            if isHDR { piece.preferredDynamicRange = .high }
            layer?.addSublayer(piece)
        }
    }
}

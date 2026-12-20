import AppKit
import QuartzCore

/// All entrance effects are presentation-only. Text entry, layout and
/// hit testing use the final geometry from the first frame.
enum LauncherMotion {
    static func enter(root: CALayer, glass: NSRect, mark: CALayer?, rim: CALayer) {
        root.removeAnimation(forKey: "arrival")
        mark?.removeAnimation(forKey: "mark")
        rim.removeAnimation(forKey: "glint")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.095
        root.add(fade, forKey: "fade")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        // Anchor the spring on the field, not the much taller backing window.
        // This keeps the trajectory identical with or without Home sections.
        let field = CGPoint(x: glass.midX, y: glass.maxY - LauncherController.fieldHeight / 2)
        spring(root, key: "arrival", pivot: field, from: CATransform3DMakeScale(0.914, 0.95, 1),
               lift: 7, stiffness: 680, damping: 39)

        if let mark {
            let turn = CATransform3DMakeRotation(-0.32, 0, 0, 1)
            spring(mark, key: "mark", pivot: CGPoint(x: mark.bounds.midX, y: mark.bounds.midY),
                   from: CATransform3DScale(turn, 0.66, 0.66, 1), lift: 0, stiffness: 510, damping: 28)
        }

        // A single narrow highlight follows the lip of the opaque surface.
        let sweep = CABasicAnimation(keyPath: "transform.translation.x")
        sweep.fromValue = -glass.width * 0.7
        sweep.toValue = glass.width * 0.7
        sweep.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.58, 0.32, 1)
        let glow = CAKeyframeAnimation(keyPath: "opacity")
        glow.values = [0, 1, 0.75, 0]
        glow.keyTimes = [0, 0.22, 0.56, 1]
        let glint = CAAnimationGroup()
        glint.duration = 0.45
        sweep.duration = glint.duration
        glow.duration = glint.duration
        glint.animations = [sweep, glow]
        rim.add(glint, forKey: "glint")
    }

    private static func spring(_ layer: CALayer, key: String, pivot: CGPoint, from: CATransform3D,
                               lift: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        let x = pivot.x - layer.anchorPoint.x * layer.bounds.width
        let y = pivot.y - layer.anchorPoint.y * layer.bounds.height
        var transform = CATransform3DMakeTranslation(-x, -y, 0)
        transform = CATransform3DConcat(transform, from)
        transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(x, y - lift, 0))
        let animation = CASpringAnimation(keyPath: "transform")
        animation.fromValue = transform
        animation.toValue = CATransform3DIdentity
        animation.stiffness = stiffness
        animation.damping = damping
        animation.duration = animation.settlingDuration
        layer.add(animation, forKey: key)
    }
}

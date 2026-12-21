import AppKit
import QuicklyKit

extension SkillPicture {
    /// Draws in a flipped coordinate system, on a 100-point grid.
    func draw(in rect: NSRect, ink: NSColor, paper: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 100, y: rect.height / 100)
        let quiet = ink.withAlphaComponent(0.22)
        func capsule(_ rect: NSRect) -> NSBezierPath {
            NSBezierPath(roundedRect: rect, xRadius: min(rect.width, rect.height) / 2, yRadius: min(rect.width, rect.height) / 2)
        }
        switch self {
        case .dial(let filled):
            // Clockwise from the top. The view is flipped, so y grows downward.
            func point(_ turn: Double, _ radius: Double) -> NSPoint {
                NSPoint(x: 50 + radius * sin(turn * 2 * .pi), y: 50 - radius * cos(turn * 2 * .pi))
            }
            let ticks = NSBezierPath()
            for tick in 0..<60 {
                ticks.move(to: point(Double(tick) / 60, 41))
                ticks.line(to: point(Double(tick) / 60, 47))
            }
            ticks.lineWidth = 1.5
            ink.withAlphaComponent(0.45).setStroke()
            ticks.stroke()
            guard filled > 0.004 else { break }
            let wedge = NSBezierPath()
            wedge.move(to: NSPoint(x: 50, y: 50))
            let steps = max(2, Int(filled * 90))
            for step in 0...steps { wedge.line(to: point(filled * Double(step) / Double(steps), 33)) }
            wedge.close()
            ink.setFill()
            wedge.fill()
        case .levels(let filled, let count):
            let pitch = 100 / CGFloat(count)
            for bar in 0..<count {
                let height = 14 + 76 * CGFloat(bar) / CGFloat(max(1, count - 1))
                (bar < filled ? ink : quiet).setFill()
                NSRect(x: CGFloat(bar) * pitch + 1.5, y: 94 - height, width: pitch - 3, height: height).fill()
            }
        case .choices(let count, let selected):
            // The first choice sits on top, as in a fanned hand of cards.
            let radius: CGFloat = 26, step = min(22, (100 - 2 * radius - 4) / CGFloat(max(1, count - 1)))
            let start = 50 - step * CGFloat(count - 1) / 2
            for index in (0..<count).reversed() {
                let disc = NSBezierPath(ovalIn: NSRect(x: start + step * CGFloat(index) - radius, y: 50 - radius, width: radius * 2, height: radius * 2))
                (index == selected ? ink : paper).setFill()
                disc.fill()
                (index == selected ? paper : ink.withAlphaComponent(0.55)).setStroke()
                disc.lineWidth = index == selected ? 3 : 1.5
                disc.stroke()
            }
        case .toggle(let on):
            let track = capsule(NSRect(x: 8, y: 28, width: 84, height: 44))
            (on ? ink : quiet).setFill()
            track.fill()
            paper.setFill()
            NSBezierPath(ovalIn: NSRect(x: on ? 54 : 14, y: 34, width: 32, height: 32)).fill()
        case .words:
            quiet.setFill()
            capsule(NSRect(x: 6, y: 20, width: 88, height: 9)).fill()
            capsule(NSRect(x: 6, y: 45, width: 70, height: 9)).fill()
            ink.setFill()
            capsule(NSRect(x: 6, y: 70, width: 40, height: 9)).fill()
            NSRect(x: 54, y: 62, width: 3.5, height: 25).fill()
        case .button:
            quiet.setFill()
            capsule(NSRect(x: 8, y: 42, width: 84, height: 40)).fill()
            ink.setFill()
            capsule(NSRect(x: 8, y: 26, width: 84, height: 40)).fill()
        case .window:
            let frame = NSBezierPath(roundedRect: NSRect(x: 8, y: 16, width: 84, height: 68), xRadius: 10, yRadius: 10)
            quiet.setFill()
            frame.fill()
            ink.setFill()
            context.saveGState()
            frame.addClip()
            NSRect(x: 8, y: 16, width: 84, height: 18).fill()
            context.restoreGState()
        }
    }
}

import AppKit

/// Monochrome illustrations shared by Home and the review card. The
/// artwork is decorative only. A skill's name and actions stay unchanged.
enum VeilArt {
    case eclipse, dial, layers

    init(title: String) {
        let words = Set(title.lowercased().split(whereSeparator: { !$0.isLetter }))
        if !words.isDisjoint(with: ["appearance", "dark", "light", "theme", "brightness"]) {
            self = .eclipse
        } else if !words.isDisjoint(with: ["timer", "alarm", "stopwatch", "countdown", "reminder", "minutes"]) {
            self = .dial
        } else {
            self = .layers
        }
    }

    /// Draw in a flipped coordinate system, using a 100-point design grid.
    func draw(in rect: NSRect, ink: NSColor, paper: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 100, y: rect.height / 100)
        switch self {
        case .eclipse:
            let sphere = NSBezierPath(ovalIn: NSRect(x: 3, y: 3, width: 94, height: 94))
            sphere.addClip()
            NSGradient(colors: [paper, paper, ink.withAlphaComponent(0.28), ink, ink.withAlphaComponent(0.4)],
                       atLocations: [0, 0.49, 0.65, 0.83, 1], colorSpace: .sRGB)?
                .draw(fromCenter: NSPoint(x: 76, y: 58), radius: 0, toCenter: NSPoint(x: 76, y: 58), radius: 84,
                      options: .drawsAfterEndingLocation)
            ink.withAlphaComponent(0.45).setStroke()
            sphere.lineWidth = 2
            sphere.stroke()
        case .dial:
            context.translateBy(x: 50, y: 50)
            context.setLineCap(.round)
            for tick in 0..<60 {
                let major = tick.isMultiple(of: 5)
                context.setStrokeColor(ink.withAlphaComponent(major ? 1 : 0.65).cgColor)
                context.setLineWidth(major ? 2.2 : 1.2)
                context.move(to: CGPoint(x: 0, y: -46))
                context.addLine(to: CGPoint(x: 0, y: major ? -33 : -37))
                context.strokePath()
                context.rotate(by: .pi / 30)
            }
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(2.6)
            context.move(to: .zero)
            context.addLine(to: CGPoint(x: 20, y: -21))
            context.strokePath()
            context.setFillColor(ink.cgColor)
            context.fillEllipse(in: CGRect(x: -4, y: -4, width: 8, height: 8))
        case .layers:
            context.concatenate(CGAffineTransform(a: 1, b: -0.07, c: -0.19, d: 1, tx: 9, ty: 6))
            for offset in [20, 10, 0] {
                let sheet = NSBezierPath(roundedRect: NSRect(x: 13, y: 10 + CGFloat(offset), width: 74, height: 52),
                                         xRadius: 8, yRadius: 8)
                paper.setFill()
                sheet.fill()
                NSGradient(starting: ink.withAlphaComponent(0.62), ending: ink.withAlphaComponent(0.05))?
                    .draw(in: sheet, angle: 47)
                ink.withAlphaComponent(offset == 0 ? 0.95 : 0.45).setStroke()
                sheet.lineWidth = 1.3
                sheet.stroke()
            }
        }
    }

    func image(size: CGFloat) -> NSImage {
        let ink = QuicklyStyle.text, paper = QuicklyStyle.surface
        return NSImage(size: NSSize(width: size, height: size), flipped: true) { bounds in
            draw(in: bounds, ink: ink, paper: paper)
            return true
        }
    }
}

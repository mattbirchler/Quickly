import AppKit
import QuicklyKit

/// Extra light on Silver, Ice and the glowing themes. Match the palette, so changing the type or
/// corners keeps the finish, and custom colors keep their own contrast.
struct LauncherFinish {
    let ice: Bool
    private let accent: NSColor
    private let edge: NSColor
    private let rim, halo, sheen, keyLight: NSGradient

    init?(_ palette: ThemePalette, dark: Bool) {
        ice = palette == (dark ? QuicklyTheme.ice.dark : QuicklyTheme.ice.light)
        let lit = [QuicklyTheme.silver] + QuicklyTheme.glowing
        guard ice || lit.contains(where: { palette == (dark ? $0.dark : $0.light) }) else { return nil }
        let color = palette.accent.nsColor
        accent = color
        edge = color.withAlphaComponent(0.24)
        let clear = color.withAlphaComponent(0)
        rim = NSGradient(colors: [edge, color, edge], atLocations: [0, 0.12, 0.38], colorSpace: .sRGB)!
        halo = NSGradient(starting: color.withAlphaComponent(0.12), ending: clear)!
        sheen = NSGradient(starting: color.withAlphaComponent(0.09), ending: clear)!
        keyLight = NSGradient(starting: palette.text.nsColor.withAlphaComponent(0.065), ending: clear)!
    }

    /// The dots are fixed in the header, independent of query and row count.
    private static let dots: NSBezierPath = {
        let path = NSBezierPath()
        for y in stride(from: 3, to: 75, by: 6) {
            for x in stride(from: 3, to: 320, by: 6) {
                path.appendOval(in: NSRect(x: CGFloat(x), y: CGFloat(y), width: 1.5, height: 1.5))
            }
        }
        return path
    }()

    /// Scale the falloff itself so the light reaches zero before the first row.
    private func drawHalo(at x: CGFloat, width: CGFloat, height: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: x, y: 0)
        context.scaleBy(x: width, y: height)
        halo.draw(fromCenter: .zero, radius: 0, toCenter: .zero, radius: 1, options: [])
        context.restoreGState()
    }

    func drawSurface(_ path: NSBezierPath) {
        let bounds = path.bounds
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        keyLight.draw(in: bounds, angle: 65)
        drawHalo(at: 42, width: 290, height: 97)
        if ice {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.translateBy(x: bounds.maxX - 320, y: 0)
            Self.dots.addClip()
            drawHalo(at: 242, width: 234, height: 72)
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Clip the glint to the actual rounded edge, including the short idle panel.
        let edgePath = NSBezierPath()
        edgePath.append(path)
        let radius = QuicklyStyle.launcherRadius - 1.5
        edgePath.appendRoundedRect(bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        edgePath.windingRule = .evenOdd
        rim.draw(in: edgePath, angle: 0)
    }

    func drawSelection(_ path: NSBezierPath) {
        sheen.draw(in: path, angle: 0)
        edge.setStroke()
        path.stroke()
    }

    func drawKey(_ path: NSBezierPath, fill: NSColor) {
        if ice {
            // Keep the dot pattern out of the labels.
            QuicklyStyle.surface.setFill()
            path.fill()
        }
        fill.setFill()
        path.fill()
        keyLight.draw(in: path, angle: 90)
        QuicklyStyle.text.withAlphaComponent(0.14).setStroke()
        path.stroke()
    }

    private static let arrow = TextLine(NSAttributedString(string: "↩", attributes: [
        .font: NSFont.instrument(ofSize: 14, weight: .medium)
    ]))

    func drawReturn(in context: CGContext, right: CGFloat, midY: CGFloat) {
        let rect = NSRect(x: right - 26, y: midY - 10.5, width: 26, height: 21)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        if ice {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 7, color: edge.cgColor)
            accent.setFill()
            path.fill()
            context.restoreGState()
        } else {
            accent.withAlphaComponent(0.12).setFill()
            path.fill()
            edge.setStroke()
            path.stroke()
        }
        Self.arrow.draw(in: context, x: rect.midX - Self.arrow.width / 2, midY: midY,
                        maxWidth: rect.width, color: (ice ? QuicklyStyle.surface : accent).cgColor)
    }
}

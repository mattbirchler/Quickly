import AppKit

/// The line under the clipboard history: what's selected,
/// and the keys that act on it.
final class KeyBar: NSView {
    private static let nameFont = NSFont.instrument(ofSize: 13, weight: .regular)
    private static let hintFont = NSFont.instrument(ofSize: 12, weight: .medium)
    private static var hints: [String: TextLine] = [:]

    private var name = ""
    private var nameLine: TextLine?
    private var keys: [String] = []

    override var isFlipped: Bool { true }

    func show(name: String, keys: [String]) {
        guard name != self.name || keys != self.keys else { return }
        if name != self.name {
            nameLine = name.isEmpty ? nil : TextLine(NSAttributedString(string: name, attributes: [.font: Self.nameFont]))
        }
        self.name = name
        self.keys = keys
        needsDisplay = true
    }

    private static func hint(_ text: String) -> TextLine {
        if let line = hints[text] { return line }
        let line = TextLine(NSAttributedString(string: text, attributes: [.font: hintFont]))
        hints[text] = line
        return line
    }

    /// Draws key caps from the right, and returns where they leave off.
    static func draw(_ keys: [String], in context: CGContext, rightEdge: CGFloat, midY: CGFloat) -> CGFloat {
        var right = rightEdge
        for key in keys {
            let line = hint(key)
            let cap = NSRect(x: right - line.width - 6, y: midY - 10, width: line.width + 12, height: 20)
            NSColor.labelColor.withAlphaComponent(0.065).setFill()
            NSBezierPath(roundedRect: cap, xRadius: 5, yRadius: 5).fill()
            line.draw(in: context, rightEdge: right, midY: midY, color: QuicklyStyle.muted.cgColor)
            right -= line.width + 21
        }
        return right
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        let right = Self.draw(keys, in: context, rightEdge: bounds.width - 22, midY: bounds.midY)
        nameLine?.draw(in: context, x: 22, midY: bounds.midY, maxWidth: right - 22, color: QuicklyStyle.muted.cgColor)
    }
}

import AppKit
import QuicklyKit

/// One row in the launcher's list.
struct LauncherRow {
    enum Icon {
        case file(String)
        case symbol(String)
    }

    enum Action {
        case open(SearchItem)
        case copy(String)
        case spotlight(String)
        /// Hand the request to Claude to build a skill.
        case ask(String)
        /// Skip the matching and build a new skill.
        case build(String)
        /// Open a saved skill's card.
        case skill(String)
        /// Open the review card of a finished build.
        case review(String)
        case cancelRun(String)
        /// Open the skills browser.
        case skills
        /// A file or folder: Return opens it, Command-Return shows it in Finder.
        case file(String)
        /// A line of text; Return closes the panel.
        case note
    }

    var icon: Icon
    var title: String
    /// UTF-16 offsets in `title` to emphasize.
    var matches: [Int] = []
    /// Quiet text on the right: what kind of thing this is.
    var detail: String = ""
    var isRunning = false
    var action: Action
}

/// The results list. It draws itself: eight rows of text and icons take a
/// fraction of a millisecond, with no view per row and no layout pass.
final class ResultsView: NSView {
    static let rowHeight: CGFloat = 40
    static let padding: CGFloat = 6

    private(set) var rows: [LauncherRow] = []
    private(set) var selection = 0
    private var titles: [TextLine] = []
    private var details: [TextLine?] = []
    private var hoverEnabled = false
    var onActivate: ((Int) -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static func height(for count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * rowHeight + padding * 2
    }

    func show(_ rows: [LauncherRow], selecting index: Int = 0) {
        self.rows = rows
        selection = rows.isEmpty ? 0 : min(max(index, 0), rows.count - 1)
        titles = rows.map(Self.title)
        details = rows.map { $0.detail.isEmpty ? nil : Self.detail($0.detail) }
        // The list changed under the pointer; don't let a resting mouse
        // steal the selection until it moves.
        hoverEnabled = false
        needsDisplay = true
        elements = nil
        if rows.isEmpty { Spoken.forget() } else { speakSelection(afterTyping: true) }
    }

    func select(_ index: Int) {
        guard rows.indices.contains(index), selection != index else { return }
        selection = index
        needsDisplay = true
        speakSelection()
    }

    func moveSelection(by delta: Int) {
        guard !rows.isEmpty else { return }
        selection = (selection + delta + rows.count) % rows.count
        needsDisplay = true
        speakSelection()
    }

    // MARK: Accessibility

    /// The rows as elements, made the first time something asks for them.
    private var elements: [DrawnElement]?

    /// What VoiceOver says for a row: its name, what kind of thing it is,
    /// and whether it's running.
    static func spokenText(for row: LauncherRow) -> String {
        // Key hints are drawn as symbols, which don't read well aloud.
        let detail = [("⇧", "Shift "), ("⌃", "Control "), ("⌥", "Option "), ("⌘", "Command "), ("↩", "Return")]
            .reduce(row.detail) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        return ([row.title, detail] + (row.isRunning ? ["running"] : [])).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func speakSelection(afterTyping: Bool = false) {
        guard Spoken.isOn, let row = selectedRow else { return }
        Spoken.say(Self.spokenText(for: row), in: self, afterTyping: afterTyping)
        NSAccessibility.post(element: self, notification: afterTyping ? .layoutChanged : .selectedChildrenChanged)
    }

    private func rowFrame(_ index: Int) -> NSRect {
        NSRect(x: 0, y: Self.padding + CGFloat(index) * Self.rowHeight, width: bounds.width, height: Self.rowHeight)
    }

    private func rowElements() -> [DrawnElement] {
        if let elements { return elements }
        let made = rows.indices.map { index in
            DrawnElement(in: self, label: Self.spokenText(for: rows[index]),
                         frame: { [weak self] in self.map { $0.screenRect($0.rowFrame(index)) } ?? .zero },
                         selected: { [weak self] in self?.selection == index },
                         press: { [weak self] in self?.onActivate?(index) })
        }
        elements = made
        return made
    }

    override func isAccessibilityElement() -> Bool { !rows.isEmpty }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { "Results" }
    override func accessibilityChildren() -> [Any]? { rowElements() }
    override func accessibilitySelectedChildren() -> [Any]? {
        let all = rowElements()
        return all.indices.contains(selection) ? [all[selection]] : []
    }

    var selectedRow: LauncherRow? {
        rows.indices.contains(selection) ? rows[selection] : nil
    }

    // MARK: Drawing

    private static let titleFont = NSFont.systemFont(ofSize: 15, weight: .regular)
    private static let matchFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
    private static let detailFont = NSFont.systemFont(ofSize: 12, weight: .regular)
    private static let hintFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    /// Marks the characters of a title that the query matched.
    private static let matchKey = NSAttributedString.Key("QuicklyMatch")

    private static func title(for row: LauncherRow) -> TextLine {
        let text = NSMutableAttributedString(string: row.title, attributes: [.font: titleFont])
        let length = (row.title as NSString).length
        for offset in row.matches where offset < length {
            text.addAttributes([.font: matchFont, matchKey: true], range: NSRange(location: offset, length: 1))
        }
        return TextLine(text, dimsUnmarked: !row.matches.isEmpty)
    }

    /// The same few labels come up on every search, so they're laid out once.
    private static var detailLines: [String: TextLine] = [:]

    private static func detail(_ text: String) -> TextLine {
        if let line = detailLines[text] { return line }
        let line = TextLine(NSAttributedString(string: text, attributes: [.font: detailFont]))
        detailLines[text] = line
        return line
    }

    private static let returnHint = TextLine(NSAttributedString(string: "↩", attributes: [.font: hintFont]))
    private static let quickPickHints = (1...9).map {
        TextLine(NSAttributedString(string: "⌘\($0)", attributes: [.font: hintFont]))
    }

    private static var symbols: [String: NSImage] = [:]

    private static func symbol(_ name: String) -> NSImage? {
        if let image = symbols[name] { return image }
        let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        symbols[name] = image
        return image
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for (i, row) in rows.enumerated() {
            let frame = NSRect(x: 0, y: Self.padding + CGFloat(i) * Self.rowHeight, width: bounds.width, height: Self.rowHeight)
            guard frame.intersects(dirtyRect) else { continue }
            if i == selection {
                NSColor.labelColor.withAlphaComponent(0.10).setFill()
                NSBezierPath(roundedRect: frame.insetBy(dx: 8, dy: 1), xRadius: 10, yRadius: 10).fill()
            }

            let iconRect = NSRect(x: 20, y: frame.midY - 14, width: 28, height: 28)
            switch row.icon {
            case .file(let path):
                if let image = IconCache.shared.image(for: path) {
                    // The view is flipped; flip back so the icon is upright.
                    context.saveGState()
                    context.translateBy(x: 0, y: iconRect.maxY)
                    context.scaleBy(x: 1, y: -1)
                    context.interpolationQuality = .high
                    context.draw(image, in: CGRect(x: iconRect.minX, y: 0, width: iconRect.width, height: iconRect.height))
                    context.restoreGState()
                } else {
                    NSColor.labelColor.withAlphaComponent(0.08).setFill()
                    NSBezierPath(roundedRect: iconRect.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6).fill()
                }
            case .symbol(let name):
                if let symbol = Self.symbol(name) {
                    let size = symbol.size
                    symbol.draw(in: NSRect(x: iconRect.midX - size.width / 2, y: iconRect.midY - size.height / 2,
                                           width: size.width, height: size.height))
                }
            }
            if row.isRunning {
                // Like the Dock: a small dot says it's open.
                NSColor.labelColor.withAlphaComponent(0.55).setFill()
                NSBezierPath(ovalIn: NSRect(x: 9.5, y: frame.midY - 2.5, width: 5, height: 5)).fill()
            }

            // The key that picks this row.
            let label = NSColor.labelColor.cgColor
            var right = bounds.width - 22
            if i == selection {
                Self.returnHint.draw(in: context, rightEdge: right, midY: frame.midY, color: NSColor.secondaryLabelColor.cgColor)
            } else if i < 9 {
                Self.quickPickHints[i].draw(in: context, rightEdge: right, midY: frame.midY, color: NSColor.tertiaryLabelColor.cgColor)
            }
            right -= 34

            if let detail = details[i] {
                detail.draw(in: context, rightEdge: right, midY: frame.midY, color: NSColor.tertiaryLabelColor.cgColor)
                right -= detail.width + 12
            }
            titles[i].draw(in: context, x: 60, midY: frame.midY, maxWidth: right - 60, color: label)
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    private func row(at event: NSEvent) -> Int? {
        let y = convert(event.locationInWindow, from: nil).y - Self.padding
        let index = Int(floor(y / Self.rowHeight))
        return rows.indices.contains(index) && y >= 0 ? index : nil
    }

    override func mouseMoved(with event: NSEvent) {
        // The first move after the list changes only arms hovering, so rows
        // sliding under a still pointer don't change the selection.
        guard hoverEnabled else {
            hoverEnabled = true
            return
        }
        if let index = row(at: event), index != selection {
            selection = index
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let index = row(at: event) { onActivate?(index) }
    }
}

/// A line of text laid out once with Core Text and drawn many times. Colors
/// come from the caller at draw time, so the same line works in light and
/// dark mode.
struct TextLine {
    let line: CTLine
    let width: CGFloat
    private let ascent: CGFloat
    private let descent: CGFloat
    /// When set, runs without the match mark draw a little quieter.
    private let dimsUnmarked: Bool

    init(_ text: NSAttributedString, dimsUnmarked: Bool = false) {
        // Without this Core Text draws in black, whatever the context says.
        let text = NSMutableAttributedString(attributedString: text)
        text.addAttribute(NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String), value: true,
                          range: NSRange(location: 0, length: text.length))
        line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        self.ascent = ascent
        self.descent = descent
        self.dimsUnmarked = dimsUnmarked
    }

    func draw(in context: CGContext, rightEdge: CGFloat, midY: CGFloat, color: CGColor) {
        draw(in: context, x: rightEdge - width, midY: midY, maxWidth: .greatestFiniteMagnitude, color: color)
    }

    /// Draws in a flipped view, vertically centered on `midY`.
    func draw(in context: CGContext, x: CGFloat, midY: CGFloat, maxWidth: CGFloat, color: CGColor) {
        context.saveGState()
        if width > maxWidth {
            context.clip(to: CGRect(x: x, y: midY - 20, width: maxWidth, height: 40))
        }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: (midY + (ascent - descent) / 2).rounded())
        if dimsUnmarked, let runs = CTLineGetGlyphRuns(line) as? [CTRun] {
            let dim = color.copy(alpha: color.alpha * 0.72) ?? color
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                context.setFillColor(attributes["QuicklyMatch"] != nil ? color : dim)
                CTRunDraw(run, context, CFRange(location: 0, length: 0))
            }
        } else {
            context.setFillColor(color)
            for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
                CTRunDraw(run, context, CFRange(location: 0, length: 0))
            }
        }
        context.restoreGState()
    }
}

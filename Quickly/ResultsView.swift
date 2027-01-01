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
        case website(URL)
        case event(HomeEvent)
        case calendarAccess
        case copy(String)
        case spotlight(String)
        /// Hand the request to Claude to build a skill.
        case ask(String)
        case compose(String)
        /// Skip the matching and build a new skill.
        case build(String)
        /// Launch a saved skill, honoring trust and saved defaults.
        case skill(String)
        /// An ambiguous router decision needs a review even with trust on.
        case reviewChoice(String)
        /// Open the review card of a finished build.
        case review(String)
        case cancelRun(String)
        /// Run a shell command here and show what it printed.
        case run(String)
        /// Type a shell command into the user's terminal app.
        case terminal(String)
        case stopCommand(UUID)
        /// Go into file search with this text: "/report".
        case files(String)
        /// Put "@Title " in the field: the skill, then what to do with it.
        case mention(String)
        /// Run the named skill with values read from the words after it.
        case mentionRun(String, String, review: Bool)
        /// Ask Claude to change the named skill.
        case mentionChange(String, String)
        /// Open the skills browser.
        case skills
        case health
        /// Change the text selected in the app in front, as described.
        case editText(String)
        /// Choose a command from the menus of the app in front.
        case menu(MenuCommand)
        /// Bring another app's window forward: its place in the window list.
        case window(Int)
        /// Put this in the field, as if it had been typed.
        case typeText(String)
        /// Open the clipboard history.
        case clipboard
        /// Open the usage reports.
        case usage
        /// Follow a build in the launcher.
        case watchBuild(String)
        /// Answer a build's question: the job, then the answer.
        case answer(String, String)
        case activity(String?)
        case command(LauncherCommand)
        /// Something Quickly does to this Mac itself: lock, volume, Wi-Fi.
        case mac(MacCommand)
        case connections(String)
        case widget(UUID)
        case theme(String)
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
    var home: LauncherHome.Section?
    var snapshot: WidgetSnapshot?
    /// What a skill's Home card draws.
    var picture: SkillPicture?
    /// Values read out of the query for a skill row: "volume 30".
    var arguments: [String: SkillValue]?
    /// For a skill row: the words it was read from and where each value is.
    var said: Said?
    /// Clicking a suggestion fills it. Return still acts on the current request.
    var suggestion: MentionCompletion.Suggestion?
    var mentionHint: String?

    struct Said {
        /// The part of the query that went to the skill.
        var request: String
        /// False when the skill was named outright, by an alias or a mention.
        var topicRequired = true
        var spans: [InlineSpan] = []
        var completion: MentionCompletion?
    }

    var skillID: String? {
        switch action {
        case .skill(let id), .reviewChoice(let id), .mentionRun(let id, _, _): id
        default: nil
        }
    }
}

/// The results list. It draws itself: eight rows of text and icons take a
/// fraction of a millisecond, with no view per row and no layout pass.
final class ResultsView: NSView, NSViewToolTipOwner {
    static let rowHeight: CGFloat = 46
    static let padding: CGFloat = 9

    private(set) var rows: [LauncherRow] = []
    private(set) var selection = 0
    private var titles: [TextLine] = []
    private var details: [TextLine?] = []
    private var hoverEnabled = false
    var onHover: (() -> Void)?
    var onActivate: ((Int) -> Void)?
    var onTogglePin: ((Int) -> Void)?
    var onCustomize: (() -> Void)?
    private var geometry: HomeGeometry?
    var isHome: Bool { geometry != nil }
    var contentHeight: CGFloat {
        geometry?.height ?? Self.height(for: rows.count) + (rows.first?.mentionHint == nil ? 0 : 38)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static func height(for count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * rowHeight + padding * 2
    }

    func show(_ rows: [LauncherRow], selecting index: Int = 0, announce: Bool = true) {
        self.rows = rows
        if geometry != nil { removeAllToolTips() }
        geometry = rows.contains { $0.home != nil } ? HomeGeometry(rows: rows, width: LauncherController.width) : nil
        if let geometry {
            for frame in geometry.frames {
                addToolTip(frame, owner: self, userData: nil)
            }
        }
        selection = rows.isEmpty ? 0 : min(max(index, 0), rows.count - 1)
        titles = rows.map(Self.title)
        details = rows.map { $0.detail.isEmpty || $0.home != nil ? nil : Self.detail($0.detail) }
        // The list changed under the pointer; don't let a resting mouse
        // steal the selection until it moves.
        hoverEnabled = false
        needsDisplay = true
        elements = nil
        if announce {
            if rows.isEmpty { Spoken.forget() } else { speakSelection(afterTyping: true) }
        }
    }

    func select(_ index: Int) {
        guard rows.indices.contains(index), selection != index else { return }
        selection = index
        if isHome { revealSelection() }
        needsDisplay = true
        speakSelection()
    }

    func moveSelection(by delta: Int) {
        guard !rows.isEmpty else { return }
        select((selection + delta + rows.count) % rows.count)
    }

    func moveVertical(by delta: Int) {
        if let geometry { select(geometry.vertical(from: selection, delta: delta)) }
        else { moveSelection(by: delta) }
    }

    func revealSelection() {
        guard let geometry, geometry.frames.indices.contains(selection) else { return }
        var frame = geometry.frames[selection]
        if let heading = geometry.headings.last(where: { $0.y < frame.minY }), frame.minY - heading.y < 30 {
            frame.origin.y -= 26
            frame.size.height += 26
        }
        scrollToVisible(frame)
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
        let hint = row.suggestion == nil ? "" : "Tab to accept, Return to " + (row.mentionHint ?? "open")
        return ([row.title, row.home?.id.title ?? "", detail, hint] + (row.isRunning ? ["running"] : [])).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func speakSelection(afterTyping: Bool = false) {
        guard Spoken.isOn, let row = selectedRow else { return }
        Spoken.say(Self.spokenText(for: row), in: self, afterTyping: afterTyping)
        NSAccessibility.post(element: self, notification: afterTyping ? .layoutChanged : .selectedChildrenChanged)
    }

    private func rowFrame(_ index: Int) -> NSRect {
        if let geometry, geometry.frames.indices.contains(index) { return geometry.frames[index] }
        return NSRect(x: 0, y: Self.padding + CGFloat(index) * Self.rowHeight, width: bounds.width, height: Self.rowHeight)
    }

    /// A band of light across a row whose work just finished.
    func playFinish(row: Int) {
        guard rows.indices.contains(row) else { return }
        FinishLight.play(over: rowFrame(row).insetBy(dx: 8, dy: 1), in: self, cornerRadius: 11)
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
    override func accessibilityLabel() -> String? { isHome ? "Launcher home" : "Results" }
    override func accessibilityChildren() -> [Any]? { rowElements() }
    override func accessibilitySelectedChildren() -> [Any]? {
        let all = rowElements()
        return all.indices.contains(selection) ? [all[selection]] : []
    }

    var selectedRow: LauncherRow? {
        rows.indices.contains(selection) ? rows[selection] : nil
    }

    // MARK: Drawing

    private static let detailFont = NSFont.instrument(ofSize: 12, weight: .regular)
    private static let hintFont = NSFont.instrument(ofSize: 12, weight: .medium)

    /// Marks the characters of a title that the query matched.
    private static let matchKey = NSAttributedString.Key("QuicklyMatch")

    private static func title(for row: LauncherRow) -> TextLine {
        let text = NSMutableAttributedString(string: row.title, attributes: [.font: ThemeStore.shared.style.titleFont])
        let length = (row.title as NSString).length
        for offset in row.matches where offset < length {
            text.addAttributes([.font: ThemeStore.shared.style.matchFont, matchKey: true], range: NSRange(location: offset, length: 1))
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
    static func refreshSymbols() { symbols.removeAll() }

    private static func symbol(_ name: String) -> NSImage? {
        if let image = symbols[name] { return image }
        let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            .applying(.init(paletteColors: [QuicklyStyle.muted]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        symbols[name] = image
        return image
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if let geometry {
            for heading in geometry.headings {
                (heading.text as NSString).draw(at: NSPoint(x: 22, y: heading.y), withAttributes: [
                    .font: NSFont.instrument(ofSize: 12, weight: .semibold), .foregroundColor: QuicklyStyle.muted
                ])
            }
        }
        if let hint = rows.first?.mentionHint {
            let y = Self.height(for: rows.count)
            QuicklyStyle.text.withAlphaComponent(0.09).setFill()
            NSRect(x: 0, y: y, width: bounds.width, height: 1).fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.instrument(ofSize: 13, weight: .medium),
                                                             .foregroundColor: QuicklyStyle.muted]
            let left = rows.first?.suggestion == nil ? "⌥↑ ↓  Adjust" : "⇥  Accept"
            (left as NSString).draw(at: NSPoint(x: 23, y: y + 9), withAttributes: attributes)
            if let request = rows.first?.said?.request, !request.isEmpty {
                let change = "⌘↩  Change skill" as NSString
                change.draw(at: NSPoint(x: (bounds.width - change.size(withAttributes: attributes).width) / 2, y: y + 9),
                            withAttributes: attributes)
            }
            let right = ("↩  " + hint) as NSString
            right.draw(at: NSPoint(x: bounds.width - 23 - right.size(withAttributes: attributes).width, y: y + 9), withAttributes: attributes)
        }
        let finish = ThemeStore.shared.style.finish(for: effectiveAppearance)
        for (i, row) in rows.enumerated() {
            let frame = rowFrame(i)
            guard frame.intersects(dirtyRect) else { continue }
            if let section = row.home {
                drawCard(row, index: i, frame: frame, section: section, in: context)
                continue
            }
            if i == selection {
                QuicklyStyle.selected.setFill()
                let radius = (ThemeStore.shared.style.radius * 0.45).rounded()
                let shape = NSBezierPath(roundedRect: frame.insetBy(dx: 10, dy: 1), xRadius: radius, yRadius: radius)
                shape.fill()
                finish?.drawSelection(shape)
            }

            let iconRect = NSRect(x: 22, y: frame.midY - 16, width: 32, height: 32)
            drawIcon(row.icon, in: iconRect, context: context)
            if row.isRunning {
                // Like the Dock: a small dot says it's open.
                NSColor.labelColor.withAlphaComponent(0.55).setFill()
                // Keep the dot inside the selection outline on Silver and Ice.
                let x: CGFloat = finish == nil ? 9.5 : 13.5
                NSBezierPath(ovalIn: NSRect(x: x, y: frame.midY - 2.5, width: 5, height: 5)).fill()
            }

            // The key that picks this row.
            let label = QuicklyStyle.text.cgColor
            var right = bounds.width - 22
            if row.mentionHint == nil {
                if i == selection {
                    if let finish {
                        finish.drawReturn(in: context, right: right, midY: frame.midY)
                    } else {
                        Self.returnHint.draw(in: context, rightEdge: right, midY: frame.midY, color: QuicklyStyle.highlight.cgColor)
                    }
                } else if i < 9 {
                    Self.quickPickHints[i].draw(in: context, rightEdge: right, midY: frame.midY, color: QuicklyStyle.muted.cgColor)
                }
                right -= 34
            }

            if let detail = details[i] {
                detail.draw(in: context, rightEdge: right, midY: frame.midY, color: QuicklyStyle.muted.cgColor)
                right -= detail.width + 12
            }
            titles[i].draw(in: context, x: 65, midY: frame.midY, maxWidth: right - 65, color: label)
        }
    }

    private func drawIcon(_ icon: LauncherRow.Icon, in iconRect: NSRect, context: CGContext) {
        switch icon {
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
                let ratio = iconRect.width * 0.73 / max(symbol.size.width, symbol.size.height)
                let size = NSSize(width: symbol.size.width * ratio, height: symbol.size.height * ratio)
                symbol.draw(in: NSRect(x: iconRect.midX - size.width / 2, y: iconRect.midY - size.height / 2,
                                       width: size.width, height: size.height))
            }
        }
    }

    private func drawCard(_ row: LauncherRow, index: Int, frame: NSRect, section: LauncherHome.Section, in context: CGContext) {
        let active = selection == index
        let layout = section.presentation
        let gap = CGFloat(section.gap) / 2
        let box = frame.insetBy(dx: gap, dy: gap)
        if layout == .cards {
            drawIllustration(row, index: index, box: box, section: section, in: context)
            return
        }
        let radius = min(15, ThemeStore.shared.style.radius * 0.65)
        let shape = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
        if active || [.buttons, .tiles, .widget].contains(layout) {
            (active ? QuicklyStyle.selected : QuicklyStyle.text.withAlphaComponent(0.05)).setFill()
            shape.fill()
        }
        if layout == .widget || active {
            QuicklyStyle.text.withAlphaComponent(active ? 0.18 : 0.1).setStroke()
            shape.stroke()
        }
        if section.id == .widgets && layout == .widget {
            drawWidget(row, box: box)
            return
        }
        let size = min(CGFloat(section.size), box.width - 12)
        let centered = layout.vertical || !section.showsLabels
        let centerY = box.midY - (layout.vertical && section.showsLabels ? 10 : 0)
        let icon = NSRect(x: centered ? box.midX - size / 2 : box.minX + 10,
                          y: centerY - size / 2, width: size, height: size)
        drawIcon(row.icon, in: icon, context: context)
        if row.isRunning && section.id != .running {
            QuicklyStyle.muted.setFill()
            NSBezierPath(ovalIn: NSRect(x: icon.minX - 5, y: icon.midY - 2, width: 4, height: 4)).fill()
        }
        let hint = active ? "↩" : index < 9 ? "⌘" + String(index + 1) : ""
        let hintWidth: CGFloat = hint.isEmpty ? 0 : 28
        let side = (box.width - size) / 2
        if !centered || side >= hintWidth || layout == .widget {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.instrument(ofSize: centered ? 10 : 11, weight: .medium),
                .foregroundColor: active ? QuicklyStyle.highlight : QuicklyStyle.muted
            ]
            let x = box.maxX - (centered ? 5 : 10) - (hint as NSString).size(withAttributes: attributes).width
            (hint as NSString).draw(at: NSPoint(x: x, y: centered || layout == .widget ? box.minY + 6 : box.midY - 7), withAttributes: attributes)
        }
        guard section.showsLabels else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = centered ? .center : .left
        style.lineBreakMode = .byTruncatingTail
        let secondary: [NSAttributedString.Key: Any] = [
            .font: NSFont.instrument(ofSize: 11), .foregroundColor: QuicklyStyle.muted, .paragraphStyle: style
        ]
        var title = NSRect(x: icon.maxX + 8, y: box.midY - 8, width: max(1, box.maxX - icon.maxX - 20 - hintWidth), height: 18)
        if centered {
            title = NSRect(x: box.minX + 5, y: icon.maxY + 3, width: box.width - 10, height: 17)
        } else if layout == .widget {
            title.origin.y -= 9
            let detail = NSRect(x: title.minX, y: box.midY + 2, width: box.maxX - title.minX - 10, height: 15)
            (row.detail as NSString).draw(in: detail, withAttributes: secondary)
        } else if layout == .compact && !row.detail.isEmpty {
            let length = min(190, (row.detail as NSString).size(withAttributes: secondary).width.rounded(.up))
            let detail = NSRect(x: title.maxX - length, y: box.midY - 7, width: length, height: 16)
            (row.detail as NSString).draw(in: detail, withAttributes: secondary)
            title.size.width -= length + 12
        }
        (row.title as NSString).draw(in: title, withAttributes: [
            .font: NSFont.instrument(ofSize: centered && layout != .tiles ? 12 : 13, weight: layout == .tiles || layout == .widget ? .semibold : .medium),
            .foregroundColor: QuicklyStyle.text, .paragraphStyle: style
        ])
    }

    private func drawWidget(_ row: LauncherRow, box: NSRect) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        func line(_ text: String, y: CGFloat, width: CGFloat, size: CGFloat, muted: Bool) {
            (text as NSString).draw(in: CGRect(x: box.minX + 14, y: box.minY + y, width: width, height: size + 7),
                                    withAttributes: [.paragraphStyle: paragraph, .foregroundColor: muted ? QuicklyStyle.muted : QuicklyStyle.text,
                                                      .font: NSFont.instrument(ofSize: size, weight: muted ? .medium : .semibold)])
        }
        let width = box.width - 28
        line(row.title, y: 10, width: width, size: 12, muted: true)
        guard let snapshot = row.snapshot else {
            line(row.detail, y: 37, width: width, size: 13, muted: false)
            return
        }
        var valueWidth = width
        if let points = snapshot.points, points.count > 1, let low = points.min(), let high = points.max() {
            let chart = CGRect(x: box.maxX - 14 - width * 0.38, y: box.minY + 34, width: width * 0.38, height: 27)
            valueWidth -= chart.width + 8
            let trace = NSBezierPath()
            for (i, value) in points.enumerated() {
                let unit = high > low ? (value - low) / (high - low) : 0.5
                let point = CGPoint(x: chart.minX + CGFloat(i) * chart.width / CGFloat(points.count - 1), y: chart.maxY - unit * chart.height)
                if i == 0 { trace.move(to: point) } else { trace.line(to: point) }
            }
            trace.lineJoinStyle = .round
            trace.lineCapStyle = .round
            trace.lineWidth = 1.8
            QuicklyStyle.highlight.setStroke()
            trace.stroke()
        }
        line(snapshot.value, y: 29, width: valueWidth, size: 26, muted: false)
        line(snapshot.detail ?? "", y: 65, width: width, size: 11, muted: true)
    }

    private func drawIllustration(_ row: LauncherRow, index: Int, box: NSRect,
                                  section: LauncherHome.Section, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let active = selection == index
        let ink = QuicklyStyle.text
        let radius = min(17, QuicklyStyle.launcherRadius * 0.65)
        let shape = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        if active {
            QuicklyStyle.selected.setFill()
            shape.fill()
        } else {
            QuicklyStyle.surface.setFill()
            shape.fill()
            NSGradient(starting: ink.withAlphaComponent(0.08), ending: ink.withAlphaComponent(0.025))?
                .draw(in: shape, angle: 37)
        }
        ink.withAlphaComponent(active ? 0.45 : 0.16).setStroke()
        shape.lineWidth = active ? 1.5 : 1
        shape.stroke()
        shape.addClip()

        let shortcut: String?
        let shortcuts = ItemShortcuts.shared
        if let key = row.shortcutID, !shortcuts.unavailable.contains(key) {
            shortcut = shortcuts.assignments[key]?.display
        } else { shortcut = nil }
        let size = CGFloat(section.size)
        let centered = !section.showsLabels
        let artSize = min(box.height - (centered ? 10 : 24), size * 1.75)
        let art = NSRect(x: centered ? box.midX - artSize / 2 : box.maxX - artSize + 4,
                         y: centered ? box.midY - artSize / 2 : box.minY - 7, width: artSize, height: artSize)
        // A skill that's counting down shows how much is left, live.
        var waiting: ActiveRun?
        if case .skill(let id) = row.action {
            waiting = SkillCenter.shared.running.filter { $0.run.skill.id == id && $0.endsAt != nil }.min { $0.endsAt! < $1.endsAt! }
        }
        switch row.action {
        case .skill where row.picture != nil || waiting != nil:
            let side = centered ? min(box.height - 14, size * 1.3) : min(box.height - 44, size * 1.15)
            let picture = waiting?.fractionLeft.map { SkillPicture.dial(filled: min(1, max(0, $0))) } ?? row.picture
            picture?.draw(in: NSRect(x: centered ? box.midX - side / 2 : box.maxX - side - 12,
                                     y: centered ? box.midY - side / 2 : box.minY + 9, width: side, height: side),
                          ink: ink, paper: active ? QuicklyStyle.selected : QuicklyStyle.surface)
        case .skill:
            VeilArt(title: row.title).draw(in: art, ink: ink, paper: QuicklyStyle.surface)
        default:
            drawIcon(row.icon, in: NSRect(x: centered ? box.midX - size / 2 : box.maxX - size - 10,
                                          y: centered ? box.midY - size / 2 : box.minY + 8,
                                          width: size, height: size), context: context)
        }
        let hint = shortcut ?? (active ? "↩" : index < 9 ? "⌘" + String(index + 1) : "")
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.hintFont, .foregroundColor: active ? QuicklyStyle.highlight : QuicklyStyle.muted
        ]
        if box.minX + 18 + (hint as NSString).size(withAttributes: attributes).width < art.minX {
            (hint as NSString).draw(at: NSPoint(x: box.minX + 14, y: box.minY + 13), withAttributes: attributes)
        }
        guard section.showsLabels else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let title = NSRect(x: box.minX + 14, y: box.maxY - 31, width: box.width - 28, height: 19)
        if let left = waiting?.countdown {
            ((left + " left") as NSString).draw(in: title.offsetBy(dx: 0, dy: -17), withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold), .foregroundColor: ink, .paragraphStyle: style])
        }
        (row.title as NSString).draw(in: title, withAttributes: [
            .font: NSFont.instrument(ofSize: waiting == nil ? 14 : 12, weight: .medium),
            .foregroundColor: waiting == nil ? ink : QuicklyStyle.muted, .paragraphStyle: style])
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    private func row(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        if let geometry { return geometry.frames.firstIndex { $0.contains(point) } }
        let y = point.y - Self.padding
        let index = Int(floor(y / Self.rowHeight))
        return rows.indices.contains(index) && y >= 0 ? index : nil
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let i = geometry?.frames.firstIndex(where: { $0.contains(point) }) else { return "" }
        return [rows[i].title, rows[i].detail].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if let index = row(at: event), let id = rows[index].pinID {
            let pinned = HomeStore.shared.activeLayout.pins.contains(id)
            let item = menu.addItem(withTitle: pinned ? "Unpin from Home" : "Pin to Home", action: #selector(togglePin(_:)), keyEquivalent: "p")
            item.target = self
            item.tag = index
        }
        if let index = row(at: event), let key = rows[index].homeKey,
           !key.hasPrefix("event:"), !key.hasPrefix("site:") {
            let isHidden = HomeStore.shared.hidden.contains(key)
            let item = menu.addItem(withTitle: isHidden ? "Allow on Home" : "Hide from Home",
                                    action: #selector(toggleHidden(_:)), keyEquivalent: "")
            item.representedObject = key
            item.target = self
        }
        menu.addItem(withTitle: "Customize Home…", action: #selector(customizeHome), keyEquivalent: "").target = self
        return menu
    }

    @objc private func toggleHidden(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { HomeStore.shared.toggleHidden(id) }
    }

    @objc private func togglePin(_ sender: NSMenuItem) { onTogglePin?(sender.tag) }
    @objc private func customizeHome() { onCustomize?() }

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
            onHover?()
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

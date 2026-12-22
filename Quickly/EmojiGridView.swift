import AppKit
import QuicklyKit

/// The emoji grid: twelve to a row, with a line underneath naming the
/// selected one.
///
/// The emoji are Core Animation layers showing squares of one shared sheet
/// (see `EmojiPictures`), so a keystroke moves 72 small rectangles and draws
/// nothing.
final class EmojiGridView: NSView {
    static let columns = 12
    static let visibleRows = 6
    static let cellHeight: CGFloat = 46
    static let sidePadding: CGFloat = 14
    static let topPadding: CGFloat = 6
    static let barHeight: CGFloat = 34
    static let height = topPadding + CGFloat(visibleRows) * cellHeight + barHeight

    private let store: EmojiStore
    /// Positions in the store's table, in the order shown.
    private(set) var items: [Int] = []
    private(set) var selection = 0
    private var query = ""
    private var scroll: CGFloat = 0
    private var hoverEnabled = false
    /// The skin tone chooser, when open: the six forms of the selected emoji.
    private var toneChoices: [String] = []
    private var toneSelection = 0

    private let cells = EmojiCellsView()
    private let bar = KeyBar()
    private let message = NSTextField(labelWithString: "")

    /// What Return does, for the hint: "Paste" or "Copy".
    var pickLabel = "Paste" {
        didSet { if pickLabel != oldValue { updateBar() } }
    }
    /// Called with a position in `items`, and whether to choose a skin tone first.
    var onPick: ((Int, Bool) -> Void)?
    /// Called with a position in `items` and a tone, 0 through 5.
    var onPickTone: ((Int, Int) -> Void)?

    init(store: EmojiStore) {
        self.store = store
        super.init(frame: .zero)
        message.font = .instrument(ofSize: 13)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        message.isHidden = true
        addSubview(message)
        addSubview(cells)
        addSubview(bar)
        EmojiPictures.shared.onChange = { [weak self] in self?.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // Clicks and scrolling land here, not on the views that only draw.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func layout() {
        super.layout()
        let grid = gridRect
        cells.frame = grid
        bar.frame = NSRect(x: 0, y: grid.maxY, width: bounds.width, height: Self.barHeight)
        message.frame = NSRect(x: grid.minX, y: grid.midY - 10, width: grid.width, height: 20)
        refresh()
    }

    var isChoosingTone: Bool { !toneChoices.isEmpty }

    var selectedEmoji: Emoji? {
        items.indices.contains(selection) ? store.index.all[items[selection]] : nil
    }

    func show(_ items: [Int], query: String) {
        hoverEnabled = false
        // Opening the picker usually shows the same first page as last
        // time. Then what's on the layers is still right.
        let isSame = selection == 0 && scroll == 0 && toneChoices.isEmpty && query == self.query && items == self.items
        guard !isSame || items.isEmpty else { return }
        self.items = items
        self.query = query
        selection = 0
        scroll = 0
        toneChoices = []
        refresh()
        if items.isEmpty { Spoken.say(message.stringValue, in: self, afterTyping: true) } else { speakSelection(afterTyping: true) }
    }

    // MARK: Moving

    func move(dx: Int, dy: Int) {
        if isChoosingTone {
            toneSelection = min(max(toneSelection + dx, 0), toneChoices.count - 1)
            refresh()
            Spoken.say(Self.toneNames[toneSelection], in: self)
            return
        }
        guard !items.isEmpty else { return }
        var target = selection + dx + dy * Self.columns
        if dy > 0, target >= items.count {
            // Down from the row above a short last row lands on its end.
            target = selection / Self.columns < (items.count - 1) / Self.columns ? items.count - 1 : selection
        }
        select(target)
    }

    private func select(_ position: Int) {
        guard items.indices.contains(position), position != selection else { return }
        selection = position
        let top = CGFloat(position / Self.columns) * Self.cellHeight
        let visible = CGFloat(Self.visibleRows) * Self.cellHeight
        if top < scroll { scroll = top }
        if top + Self.cellHeight > scroll + visible { scroll = top + Self.cellHeight - visible }
        refresh()
        speakSelection()
    }

    // MARK: Picking

    func activate(choosingTone: Bool) {
        if isChoosingTone {
            onPickTone?(selection, toneSelection)
        } else if items.indices.contains(selection) {
            onPick?(selection, choosingTone)
        }
    }

    /// Opens the skin tone chooser on the selected emoji. False when it has
    /// no skin tones.
    @discardableResult
    func showTones() -> Bool {
        guard let emoji = selectedEmoji, emoji.hasTones else { return false }
        toneChoices = [emoji.character] + emoji.tones
        toneSelection = store.tone(for: emoji)
        refresh()
        Spoken.say("Skin tones, \(Self.toneNames[toneSelection])", in: self)
        return true
    }

    func closeTones() {
        toneChoices = []
        refresh()
    }

    // MARK: Accessibility

    /// The six forms in the skin tone chooser, in the order shown.
    static let toneNames = ["Default", "Light skin tone", "Medium-light skin tone", "Medium skin tone", "Medium-dark skin tone", "Dark skin tone"]

    /// The emoji on screen as elements, made when something asks for them.
    private var elements: [DrawnElement]?

    private func name(at position: Int) -> String {
        store.index.all[items[position]].name
    }

    private func speakSelection(afterTyping: Bool = false) {
        guard Spoken.isOn, !isHiddenOrHasHiddenAncestor, items.indices.contains(selection) else { return }
        Spoken.say(name(at: selection), in: self, afterTyping: afterTyping)
        NSAccessibility.post(element: self, notification: afterTyping ? .layoutChanged : .selectedChildrenChanged)
    }

    private func screenRect(inGrid rect: NSRect) -> NSRect {
        screenRect(rect.offsetBy(dx: gridRect.minX, dy: gridRect.minY))
    }

    private func cellElements() -> [DrawnElement] {
        if let elements { return elements }
        var made: [DrawnElement] = []
        if isChoosingTone, items.indices.contains(selection) {
            // While the chooser is open it's the only thing that takes a press.
            let emoji = name(at: selection)
            made = toneChoices.indices.map { tone in
                DrawnElement(in: self, label: "\(emoji), \(Self.toneNames[min(tone, Self.toneNames.count - 1)])",
                             frame: { [weak self] in self.map { $0.screenRect(inGrid: $0.toneRect(tone)) } ?? .zero },
                             selected: { [weak self] in self?.toneSelection == tone },
                             press: { [weak self] in
                                 guard let self else { return }
                                 self.toneSelection = tone
                                 self.onPickTone?(self.selection, tone)
                             })
            }
        } else if !items.isEmpty {
            let firstRow = max(0, Int(scroll / Self.cellHeight))
            let lastRow = Int((scroll + gridRect.height - 1) / Self.cellHeight)
            let all = store.index.all
            for position in (firstRow * Self.columns)..<min(items.count, (lastRow + 1) * Self.columns) {
                let emoji = all[items[position]]
                made.append(DrawnElement(in: self, label: emoji.name, help: emoji.hasTones ? "Has skin tones" : nil,
                                         frame: { [weak self] in self.map { $0.screenRect(inGrid: $0.cellRect(position)) } ?? .zero },
                                         selected: { [weak self] in self?.selection == position },
                                         press: { [weak self] in self?.onPick?(position, false) }))
            }
        }
        elements = made
        return made
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { isChoosingTone ? "Skin tones" : "Emoji" }
    override func accessibilityChildren() -> [Any]? { cellElements() }
    override func accessibilitySelectedChildren() -> [Any]? { cellElements().filter { $0.isAccessibilitySelected() } }

    // MARK: Layout

    private var gridRect: NSRect {
        NSRect(x: Self.sidePadding, y: Self.topPadding, width: bounds.width - Self.sidePadding * 2,
               height: CGFloat(Self.visibleRows) * Self.cellHeight)
    }

    private var cellWidth: CGFloat { gridRect.width / CGFloat(Self.columns) }

    /// A cell's frame inside the grid, measured from its top left.
    private func cellRect(_ position: Int) -> NSRect {
        NSRect(x: CGFloat(position % Self.columns) * cellWidth,
               y: CGFloat(position / Self.columns) * Self.cellHeight - scroll,
               width: cellWidth, height: Self.cellHeight)
    }

    /// Where the tone chooser sits: over the selected emoji, kept inside the grid.
    private var tonesRect: NSRect {
        let cell = cellRect(selection)
        let grid = gridRect
        let size = NSSize(width: cellWidth * CGFloat(toneChoices.count) + 12, height: Self.cellHeight + 12)
        let x = min(max(cell.midX - size.width / 2, 0), grid.width - size.width)
        let above = cell.minY - size.height - 2
        return NSRect(x: x, y: above >= 0 ? above : cell.maxY + 2, width: size.width, height: size.height)
    }

    private func toneRect(_ tone: Int) -> NSRect {
        let strip = tonesRect
        return NSRect(x: strip.minX + 6 + CGFloat(tone) * cellWidth, y: strip.minY + 6, width: cellWidth, height: Self.cellHeight)
    }

    /// Puts the current state on the layers and the bar.
    func applyTheme() {
        cells.updateColors()
        bar.needsDisplay = true
    }

    func refresh() {
        elements = nil
        guard bounds.width > 0 else { return }
        let all = store.index.all
        var shown: [EmojiCellsView.Cell] = []
        if !items.isEmpty {
            let firstRow = max(0, Int(scroll / Self.cellHeight))
            let lastRow = Int((scroll + gridRect.height - 1) / Self.cellHeight)
            let range = (firstRow * Self.columns)..<min(items.count, (lastRow + 1) * Self.columns)
            shown.reserveCapacity(range.count)
            for position in range {
                shown.append(EmojiCellsView.Cell(emoji: store.shown(all[items[position]]), frame: cellRect(position)))
            }
        }
        var tones: EmojiCellsView.Tones?
        if isChoosingTone {
            tones = EmojiCellsView.Tones(
                card: tonesRect,
                cells: toneChoices.enumerated().map { EmojiCellsView.Cell(emoji: $1, frame: toneRect($0)) },
                selected: toneRect(toneSelection))
        }
        cells.show(shown, selected: items.isEmpty ? nil : cellRect(selection), tones: tones)

        let text = items.isEmpty ? (store.isLoaded ? "No emoji for “\(query)”" : "Loading emoji") : ""
        if message.stringValue != text { message.stringValue = text }
        message.isHidden = text.isEmpty
        updateBar()
    }

    private func updateBar() {
        var keys: [String] = []
        if isChoosingTone {
            keys = ["↩ Choose", "esc Back"]
        } else if let emoji = selectedEmoji {
            keys = ["↩ " + pickLabel] + (emoji.hasTones ? ["⌥↩ Skin tone"] : [])
        }
        let name = selectedEmoji.map { $0.name.prefix(1).uppercased() + $0.name.dropFirst() } ?? ""
        bar.show(name: name, keys: keys)
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    /// The pointer's place inside the grid, measured from its top left.
    private func gridPoint(_ event: NSEvent) -> NSPoint? {
        let point = convert(event.locationInWindow, from: nil)
        let grid = gridRect
        return grid.contains(point) ? NSPoint(x: point.x - grid.minX, y: point.y - grid.minY) : nil
    }

    private func position(at event: NSEvent) -> Int? {
        guard let point = gridPoint(event) else { return nil }
        let column = min(Int(point.x / cellWidth), Self.columns - 1)
        let position = Int((point.y + scroll) / Self.cellHeight) * Self.columns + column
        return items.indices.contains(position) ? position : nil
    }

    private func tone(at event: NSEvent) -> Int? {
        guard let point = gridPoint(event) else { return nil }
        return toneChoices.indices.first { toneRect($0).contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        // The first move after the grid changes only arms hovering, so emoji
        // sliding under a still pointer don't change the selection.
        guard hoverEnabled else {
            hoverEnabled = true
            return
        }
        if isChoosingTone {
            if let tone = tone(at: event), tone != toneSelection {
                toneSelection = tone
                refresh()
            }
        } else if let position = position(at: event), position != selection {
            selection = position
            refresh()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isChoosingTone {
            if let tone = tone(at: event) {
                onPickTone?(selection, tone)
            } else {
                closeTones()
            }
        } else if let position = position(at: event) {
            selection = position
            refresh()
            onPick?(position, event.modifierFlags.contains(.option))
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard !isChoosingTone else { return }
        let rows = CGFloat((items.count + Self.columns - 1) / Self.columns)
        let limit = max(0, rows * Self.cellHeight - gridRect.height)
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * Self.cellHeight / 3
        // Whole pixels, so the emoji stay sharp mid-scroll.
        let moved = (min(max(scroll - delta, 0), limit) * 2).rounded() / 2
        guard moved != scroll else { return }
        scroll = moved
        hoverEnabled = false
        refresh()
    }
}

/// The emoji themselves: a pool of layers, each showing one square of the
/// shared sheet. Frames come in measured from the top left.
private final class EmojiCellsView: NSView {
    struct Cell {
        let emoji: String
        let frame: CGRect
    }

    struct Tones {
        let card: CGRect
        let cells: [Cell]
        let selected: CGRect
    }

    private let highlight = CALayer()
    private let cellLayers = CALayer()
    private var pool: [CALayer] = []
    private let toneLayers = CALayer()
    private let toneCard = CALayer()
    private let toneHighlight = CALayer()
    private var tonePool: [CALayer] = []

    init() {
        super.init(frame: .zero)
        // This view hosts its own layers; AppKit draws nothing into it.
        let root = CALayer()
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        highlight.cornerRadius = 10
        highlight.cornerCurve = .continuous
        toneHighlight.cornerRadius = 10
        toneHighlight.cornerCurve = .continuous
        toneCard.cornerRadius = 14
        toneCard.cornerCurve = .continuous
        toneCard.borderWidth = 1
        toneCard.shadowOpacity = 0.25
        toneCard.shadowRadius = 14
        toneCard.shadowOffset = CGSize(width: 0, height: -4)
        toneLayers.isHidden = true
        toneLayers.addSublayer(toneCard)
        toneLayers.addSublayer(toneHighlight)
        root.addSublayer(highlight)
        root.addSublayer(cellLayers)
        root.addSublayer(toneLayers)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let wash = QuicklyStyle.selected.cgColor
            for selection in [highlight, toneHighlight] {
                selection.backgroundColor = wash
                selection.borderColor = QuicklyStyle.highlight.cgColor
                selection.borderWidth = 1.5
            }
            toneCard.backgroundColor = QuicklyStyle.surface.cgColor
            toneCard.borderColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
        }
    }

    /// Layers count from the bottom left.
    private func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    func show(_ cells: [Cell], selected: CGRect?, tones: Tones?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let selected {
            highlight.frame = flipped(selected.insetBy(dx: 3, dy: 2))
            highlight.isHidden = false
        } else {
            highlight.isHidden = true
        }
        place(cells, in: &pool, parent: cellLayers)
        if let tones {
            toneLayers.isHidden = false
            toneCard.frame = flipped(tones.card)
            toneHighlight.frame = flipped(tones.selected.insetBy(dx: 3, dy: 2))
            place(tones.cells, in: &tonePool, parent: toneLayers)
        } else {
            toneLayers.isHidden = true
        }
        CATransaction.commit()
    }

    private func place(_ cells: [Cell], in pool: inout [CALayer], parent: CALayer) {
        while pool.count < cells.count {
            let layer = CALayer()
            layer.magnificationFilter = .nearest
            layer.minificationFilter = .nearest
            parent.addSublayer(layer)
            pool.append(layer)
        }
        let side = EmojiPictures.side
        for (layer, cell) in zip(pool, cells) {
            guard let picture = EmojiPictures.shared.picture(for: cell.emoji) else {
                layer.isHidden = true
                continue
            }
            let frame = flipped(cell.frame)
            // On whole pixels, so the picture isn't blurred.
            layer.frame = CGRect(x: ((frame.midX - side / 2) * 2).rounded() / 2, y: ((frame.midY - side / 2) * 2).rounded() / 2,
                                 width: side, height: side)
            layer.contents = picture.contents
            layer.contentsRect = picture.rect
            layer.isHidden = false
        }
        for layer in pool.dropFirst(cells.count) where !layer.isHidden { layer.isHidden = true }
    }
}

/// The line under the emoji grid and the clipboard history: what's selected,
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

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        var right = bounds.width - 22
        for key in keys {
            let line = Self.hint(key)
            let cap = NSRect(x: right - line.width - 6, y: bounds.midY - 10, width: line.width + 12, height: 20)
            NSColor.labelColor.withAlphaComponent(0.065).setFill()
            NSBezierPath(roundedRect: cap, xRadius: 5, yRadius: 5).fill()
            line.draw(in: context, rightEdge: right, midY: bounds.midY, color: QuicklyStyle.muted.cgColor)
            right -= line.width + 21
        }
        nameLine?.draw(in: context, x: 22, midY: bounds.midY, maxWidth: right - 22, color: QuicklyStyle.muted.cgColor)
    }
}

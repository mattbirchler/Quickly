import AppKit
import QuicklyKit

/// The emoji picker: the grid in sections, a strip of icons for getting
/// around them, and a closer look at the selected one.
///
/// The emoji are Core Animation layers showing squares of one shared sheet
/// (see `EmojiPictures`), so a keystroke moves about 50 small rectangles and
/// draws only the line at the bottom.
final class EmojiGridView: NSView {
    static let columns = 10
    static let cellHeight: CGFloat = 52
    static let headerHeight: CGFloat = 28
    static let sidePadding: CGFloat = 14
    /// Above the first row while searching, where there's no header.
    static let topPadding: CGFloat = 6
    static let gridHeight: CGFloat = 274
    /// As tall as the launcher's longest list. The window has no more room.
    static let height = gridHeight + EmojiStrip.height + EmojiPreview.height

    /// One form of an emoji in the tray: a person, woman or man in one skin tone.
    struct Version {
        /// Position in the store's table.
        let index: Int
        let tone: Int
        let text: String
    }

    private let store: EmojiStore
    /// Positions in the store's table, in the order shown. One can be here
    /// twice: with the ones used most, and in its own section.
    private(set) var items: [Int] = []
    private(set) var selection = 0
    /// The headed stretches of `items`, or none while searching.
    private var sections: [Section] = []
    private var query = ""
    private var showing: String?
    private var scroll: CGFloat = 0
    private var hoverEnabled = false
    /// The section the strip points at: the selected emoji's, or the one
    /// scrolled to.
    private var current = 0
    /// The tray, when open: every form of the selected emoji.
    private var versions: [Version] = []
    private var versionColumns = 6
    private var version = 0
    private var springsTray = false

    private struct Section {
        let kind: EmojiSection.Kind
        let start: Int
        let count: Int
        /// Where its header is, from the top of everything.
        let y: CGFloat
    }

    private let cells = EmojiCellsView()
    private let strip = EmojiStrip()
    private let preview = EmojiPreview()
    private let message = NSTextField(labelWithString: "")

    /// What Return does, for the hint: "Paste" or "Copy".
    var pickLabel = "Paste" {
        didSet { if pickLabel != oldValue { updatePreview() } }
    }
    /// Called with a position in `items`.
    var onPick: ((Int) -> Void)?
    var onPickVersion: ((Version) -> Void)?

    init(store: EmojiStore) {
        self.store = store
        super.init(frame: .zero)
        message.font = .instrument(ofSize: 13)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        message.isHidden = true
        addSubview(message)
        addSubview(cells)
        addSubview(strip)
        addSubview(preview)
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
        strip.frame = NSRect(x: 0, y: grid.maxY, width: bounds.width, height: EmojiStrip.height)
        preview.frame = NSRect(x: 0, y: strip.frame.maxY, width: bounds.width, height: EmojiPreview.height)
        message.frame = NSRect(x: grid.minX, y: grid.midY - 10, width: grid.width, height: 20)
        refresh()
    }

    var isChoosingVersion: Bool { !versions.isEmpty }

    var selectedEmoji: Emoji? {
        items.indices.contains(selection) ? store.index.all[items[selection]] : nil
    }

    /// Everything, in sections.
    func browse(_ shown: [EmojiSection]) {
        var sections: [Section] = [], y: CGFloat = 0, start = 0
        for section in shown {
            sections.append(Section(kind: section.kind, start: start, count: section.items.count, y: y))
            start += section.items.count
            y += Self.headerHeight + CGFloat(Self.rows(section.items.count)) * Self.cellHeight
        }
        show(shown.flatMap(\.items), sections: sections, showing: nil, query: "")
    }

    /// What a search found.
    func show(_ matches: EmojiMatches, query: String) {
        show(matches.items, sections: [], showing: matches.showing, query: query)
    }

    private func show(_ items: [Int], sections: [Section], showing: String?, query: String) {
        hoverEnabled = false
        // Opening the picker usually shows the same first page as last
        // time. Then what's on the layers is still right.
        let isSame = selection == 0 && scroll == 0 && versions.isEmpty && query == self.query && items == self.items
            && sections.isEmpty == self.sections.isEmpty
        guard !isSame || items.isEmpty else { return }
        self.items = items
        self.sections = sections
        self.showing = showing
        self.query = query
        selection = 0
        scroll = 0
        current = 0
        versions = []
        refresh()
        if items.isEmpty { Spoken.say(message.stringValue, in: self, afterTyping: true) } else { speakSelection(afterTyping: true) }
    }

    // MARK: Moving

    func move(dx: Int, dy: Int) {
        if isChoosingVersion {
            let target = version + dx + dy * versionColumns
            guard versions.indices.contains(target), target != version else { return }
            version = target
            refresh()
            Spoken.say(name(of: versions[version]), in: self)
            return
        }
        guard !items.isEmpty else { return }
        if dy == 0 { return select(selection + dx) }
        // Down or up a row, into the next section when this one runs out,
        // and to the end of a row too short to have this column.
        let (start, count) = stretch(of: selection)
        let local = selection - start, column = local % Self.columns
        let row = local / Self.columns + dy
        if row < 0 {
            guard start > 0 else { return }
            let above = stretch(of: start - 1)
            select(above.start + min((Self.rows(above.count) - 1) * Self.columns + column, above.count - 1))
        } else if row >= Self.rows(count) {
            guard start + count < items.count else { return }
            let below = stretch(of: start + count)
            select(below.start + min(column, below.count - 1))
        } else {
            select(start + min(row * Self.columns + column, count - 1))
        }
    }

    /// Tab goes to the next section and Shift-Tab to the one before, around
    /// the ends. With no sections, or in the tray, it's one step along.
    func tab(back: Bool) {
        guard !sections.isEmpty, !isChoosingVersion else { return move(dx: back ? -1 : 1, dy: 0) }
        open(section: (current + (back ? sections.count - 1 : 1)) % sections.count)
    }

    private func open(section index: Int) {
        guard sections.indices.contains(index) else { return }
        hoverEnabled = false
        versions = []
        current = index
        selection = sections[index].start
        scroll = min(sections[index].y, scrollLimit)
        refresh()
        Spoken.say("\(sections[index].kind.title). \(name(at: selection))", in: self)
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
    }

    private func select(_ position: Int) {
        guard items.indices.contains(position), position != selection else { return }
        selection = position
        current = sectionIndex(of: position)
        let top = y(of: position)
        if top - topInset < scroll { scroll = max(0, top - (sections.isEmpty ? Self.topPadding : Self.headerHeight)) }
        if top + Self.cellHeight > scroll + Self.gridHeight { scroll = top + Self.cellHeight - Self.gridHeight }
        refresh()
        speakSelection()
    }

    // MARK: Picking

    func activate(choosingVersion: Bool) {
        if isChoosingVersion {
            onPickVersion?(versions[version])
        } else if choosingVersion {
            showVersions()
        } else if items.indices.contains(selection) {
            onPick?(selection)
        }
    }

    /// "Versions" when there's a person, woman and man to choose from, "Skin
    /// tone" when that's all there is, and nil when there's only the one form.
    var versionsLabel: String? {
        guard let emoji = selectedEmoji else { return nil }
        return store.index.family(of: items[selection]).count > 1 ? "Versions" : emoji.hasTones ? "Skin tone" : nil
    }

    /// Opens the tray on the selected emoji. False when it has one form.
    @discardableResult
    func showVersions() -> Bool {
        guard versionsLabel != nil else { return false }
        let family = store.index.family(of: items[selection])
        let hasTones = family.contains { store.index.all[$0].hasTones }
        versions = family.flatMap { index in
            let emoji = store.index.all[index]
            return ([emoji.character] + emoji.tones).enumerated().map { Version(index: index, tone: $0, text: $1) }
        }
        versionColumns = hasTones ? Self.toneNames.count : versions.count
        let tone = store.tone(for: store.index.all[items[selection]])
        version = versions.firstIndex { $0.index == items[selection] && $0.tone == tone } ?? 0
        springsTray = true
        refresh()
        Spoken.say("\(versionsLabel ?? ""), \(name(of: versions[version]))", in: self)
        return true
    }

    func closeVersions() {
        versions = []
        refresh()
    }

    /// Where the emoji being picked is on screen, for lifting it off the grid.
    var pickedFrame: NSRect {
        screenRect(inGrid: isChoosingVersion ? versionRect(version) : items.isEmpty ? .zero : cellRect(selection))
    }

    // MARK: Accessibility

    /// The six forms in a row of the tray, in the order shown.
    static let toneNames = ["Default", "Light skin tone", "Medium-light skin tone", "Medium skin tone", "Medium-dark skin tone", "Dark skin tone"]

    /// The emoji on screen as elements, made when something asks for them.
    private var elements: [DrawnElement]?

    private func name(at position: Int) -> String {
        store.index.all[items[position]].name
    }

    private func name(of version: Version) -> String {
        store.index.all[version.index].name + ", " + Self.toneNames[min(version.tone, Self.toneNames.count - 1)].lowercased()
    }

    private func speakSelection(afterTyping: Bool = false) {
        guard Spoken.isOn, !isHiddenOrHasHiddenAncestor, items.indices.contains(selection) else { return }
        let instead = showing.map { "Showing \($0). " } ?? ""
        Spoken.say((afterTyping ? instead : "") + name(at: selection), in: self, afterTyping: afterTyping)
        NSAccessibility.post(element: self, notification: afterTyping ? .layoutChanged : .selectedChildrenChanged)
    }

    private func screenRect(inGrid rect: NSRect) -> NSRect {
        screenRect(rect.offsetBy(dx: gridRect.minX, dy: gridRect.minY))
    }

    private func cellElements() -> [DrawnElement] {
        if let elements { return elements }
        var made: [DrawnElement] = []
        if isChoosingVersion {
            // While the tray is open it's the only thing that takes a press.
            made = versions.indices.map { index in
                DrawnElement(in: self, label: name(of: versions[index]),
                             frame: { [weak self] in self.map { $0.screenRect(inGrid: $0.versionRect(index)) } ?? .zero },
                             selected: { [weak self] in self?.version == index },
                             press: { [weak self] in
                                 guard let self, versions.indices.contains(index) else { return }
                                 version = index
                                 onPickVersion?(versions[index])
                             })
            }
        } else if !items.isEmpty {
            let all = store.index.all
            for position in visiblePositions() {
                let index = items[position], emoji = all[index]
                let help = store.index.family(of: index).count > 1 ? "Has other versions" : emoji.hasTones ? "Has skin tones" : nil
                made.append(DrawnElement(in: self, label: emoji.name, help: help,
                                         frame: { [weak self] in self.map { $0.screenRect(inGrid: $0.cellRect(position)) } ?? .zero },
                                         selected: { [weak self] in self?.selection == position },
                                         press: { [weak self] in self?.onPick?(position) }))
            }
            for (index, section) in sections.enumerated() {
                made.append(DrawnElement(in: self, label: "Go to " + section.kind.title,
                                         frame: { [weak self] in self.map { $0.screenRect($0.strip.iconRect(index).offsetBy(dx: 0, dy: $0.strip.frame.minY)) } ?? .zero },
                                         selected: { [weak self] in self?.current == index },
                                         press: { [weak self] in self?.open(section: index) }))
            }
        }
        elements = made
        return made
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { isChoosingVersion ? versionsLabel : "Emoji" }
    override func accessibilityChildren() -> [Any]? { cellElements() }
    override func accessibilitySelectedChildren() -> [Any]? { cellElements().filter { $0.isAccessibilitySelected() } }

    // MARK: Layout

    private static func rows(_ count: Int) -> Int { (count + columns - 1) / columns }

    private var gridRect: NSRect {
        NSRect(x: Self.sidePadding, y: 0, width: bounds.width - Self.sidePadding * 2, height: Self.gridHeight)
    }

    private var cellWidth: CGFloat { gridRect.width / CGFloat(Self.columns) }

    /// The band at the top that names the section scrolled to. Emoji go
    /// under it.
    private var topInset: CGFloat { sections.isEmpty ? 0 : Self.headerHeight }

    private var scrollLimit: CGFloat {
        let height = sections.last.map { $0.y + Self.headerHeight + CGFloat(Self.rows($0.count)) * Self.cellHeight }
            ?? Self.topPadding + CGFloat(Self.rows(items.count)) * Self.cellHeight
        return max(0, height - Self.gridHeight)
    }

    private func sectionIndex(of position: Int) -> Int { sections.lastIndex { $0.start <= position } ?? 0 }

    /// The section a position is in, or everything while searching.
    private func stretch(of position: Int) -> (start: Int, count: Int) {
        guard !sections.isEmpty else { return (0, items.count) }
        let section = sections[sectionIndex(of: position)]
        return (section.start, section.count)
    }

    /// The top of a position's row, from the top of everything.
    private func y(of position: Int) -> CGFloat {
        guard !sections.isEmpty else { return Self.topPadding + CGFloat(position / Self.columns) * Self.cellHeight }
        let section = sections[sectionIndex(of: position)]
        return section.y + Self.headerHeight + CGFloat((position - section.start) / Self.columns) * Self.cellHeight
    }

    /// A cell's frame inside the grid, measured from its top left.
    private func cellRect(_ position: Int) -> NSRect {
        let column = (position - stretch(of: position).start) % Self.columns
        return NSRect(x: CGFloat(column) * cellWidth, y: y(of: position) - scroll, width: cellWidth, height: Self.cellHeight)
    }

    private func visiblePositions() -> [Int] {
        func visible(start: Int, count: Int, top: CGFloat) -> Range<Int> {
            let first = max(0, Int((scroll - top) / Self.cellHeight)) * Self.columns
            let last = max(0, Int(((scroll + Self.gridHeight - top) / Self.cellHeight).rounded(.up))) * Self.columns
            return start + min(first, count)..<start + min(max(first, last), count)
        }
        guard !sections.isEmpty else { return Array(visible(start: 0, count: items.count, top: Self.topPadding)) }
        return sections.filter { $0.y < scroll + Self.gridHeight }
            .flatMap { visible(start: $0.start, count: $0.count, top: $0.y + Self.headerHeight) }
    }

    /// Where the tray sits: over the selected emoji, or under it when
    /// there's more room, and always inside the grid.
    private var trayRect: NSRect {
        let cell = cellRect(selection), grid = gridRect
        let rows = (versions.count + versionColumns - 1) / max(1, versionColumns)
        let size = NSSize(width: cellWidth * CGFloat(versionColumns) + 12, height: Self.cellHeight * CGFloat(rows) + 12)
        let x = min(max(cell.midX - size.width / 2, 2), grid.width - size.width - 2)
        let above = cell.minY - size.height - 2
        return NSRect(x: x, y: above >= 2 ? above : min(cell.maxY + 2, grid.height - size.height - 2), width: size.width, height: size.height)
    }

    private func versionRect(_ index: Int) -> NSRect {
        let tray = trayRect
        return NSRect(x: tray.minX + 6 + CGFloat(index % versionColumns) * cellWidth,
                      y: tray.minY + 6 + CGFloat(index / versionColumns) * Self.cellHeight, width: cellWidth, height: Self.cellHeight)
    }

    /// Puts the current state on the layers and the bar.
    func applyTheme() {
        cells.updateColors()
        strip.updateColors()
        preview.needsDisplay = true
    }

    func refresh() {
        elements = nil
        guard bounds.width > 0 else { return }
        let all = store.index.all
        let shown = visiblePositions().map { EmojiCellsView.Cell(emoji: store.shown(all[items[$0]]), frame: cellRect($0)) }
        // The section scrolled to keeps its name at the top until the next
        // one's pushes it off.
        let pinned = sections.lastIndex { $0.y <= scroll } ?? 0
        let headers = sections.indices.map { index -> EmojiCellsView.Header in
            var y = sections[index].y - scroll
            if index == pinned {
                y = 0
                if index + 1 < sections.count { y = min(0, sections[index + 1].y - scroll - Self.headerHeight) }
            }
            return EmojiCellsView.Header(title: sections[index].kind.title, y: y)
        }
        var tray: EmojiCellsView.Tray?
        if isChoosingVersion {
            tray = EmojiCellsView.Tray(
                card: trayRect,
                cells: versions.indices.map { EmojiCellsView.Cell(emoji: versions[$0].text, frame: versionRect($0)) },
                selected: versionRect(version), springsFrom: springsTray ? cellRect(selection) : nil)
            springsTray = false
        }
        cells.show(shown, headers: headers, topInset: topInset, selected: items.isEmpty ? nil : cellRect(selection), tray: tray)
        if sections.isEmpty {
            let count = items.count == 1 ? "1 match" : "\(items.count.formatted()) matches"
            strip.show(note: items.isEmpty ? "" : count, showing: showing)
        } else {
            strip.show(sections.map(\.kind), current: current)
        }

        let text = items.isEmpty ? (store.isLoaded ? "No emoji for “\(query)”" : "Loading emoji") : ""
        if message.stringValue != text { message.stringValue = text }
        message.isHidden = text.isEmpty
        updatePreview()
    }

    private func updatePreview() {
        guard let emoji = selectedEmoji else { return preview.show(nil) }
        func capitalized(_ name: String) -> String { name.prefix(1).uppercased() + name.dropFirst() }
        if isChoosingVersion {
            let chosen = versions[version], from = store.index.all[chosen.index]
            preview.show(EmojiPreview.Content(picture: chosen.text, name: capitalized(from.name),
                                              words: from.hasTones ? [(Self.toneNames[chosen.tone], false)] : [], keys: ["↩ Choose", "esc Back"]))
        } else {
            let keys = ["↩ " + pickLabel] + (versionsLabel.map { ["⌥↩ " + $0] } ?? []) + (sections.isEmpty ? [] : ["⇥ Section"])
            let words = store.index.keywords(of: items[selection], matching: showing ?? query)
            preview.show(EmojiPreview.Content(picture: store.shown(emoji), name: capitalized(emoji.name), words: words, keys: keys))
        }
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
        guard let point = gridPoint(event), point.y >= topInset else { return nil }
        return visiblePositions().first { cellRect($0).contains(point) }
    }

    private func version(at event: NSEvent) -> Int? {
        guard let point = gridPoint(event) else { return nil }
        return versions.indices.first { versionRect($0).contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        // The first move after the grid changes only arms hovering, so emoji
        // sliding under a still pointer don't change the selection.
        guard hoverEnabled else {
            hoverEnabled = true
            return
        }
        if isChoosingVersion {
            if let hovered = version(at: event), hovered != version {
                version = hovered
                refresh()
            }
        } else if let position = position(at: event), position != selection {
            selection = position
            current = sectionIndex(of: position)
            refresh()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let place = convert(event.locationInWindow, from: nil)
        if let index = sections.indices.first(where: { strip.iconRect($0).offsetBy(dx: 0, dy: strip.frame.minY).contains(place) }) {
            open(section: index)
        } else if isChoosingVersion {
            if let clicked = version(at: event) {
                version = clicked
                onPickVersion?(versions[clicked])
            } else {
                closeVersions()
            }
        } else if let position = position(at: event) {
            selection = position
            current = sectionIndex(of: position)
            refresh()
            if !(event.modifierFlags.contains(.option) && showVersions()) { onPick?(position) }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard !isChoosingVersion else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * Self.cellHeight / 3
        // Whole pixels, so the emoji stay sharp mid-scroll.
        let moved = (min(max(scroll - delta, 0), scrollLimit) * 2).rounded() / 2
        guard moved != scroll else { return }
        scroll = moved
        current = sections.lastIndex { $0.y <= scroll } ?? 0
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

    struct Header {
        let title: String
        let y: CGFloat
    }

    struct Tray {
        let card: CGRect
        let cells: [Cell]
        let selected: CGRect
        /// The cell it opens out of, on the frame it appears.
        let springsFrom: CGRect?
    }

    /// The highlight and the emoji, cut off under the band that names the section.
    private let clip = CALayer()
    private var headerLayers: [CATextLayer] = []

    private let highlight = CALayer()
    private let cellLayers = CALayer()
    private var pool: [CALayer] = []
    private let trayLayers = CALayer()
    private let trayCard = CALayer()
    private let trayHighlight = CALayer()
    private var trayPool: [CALayer] = []

    init() {
        super.init(frame: .zero)
        // This view hosts its own layers; AppKit draws nothing into it.
        let root = CALayer()
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        highlight.cornerRadius = 10
        highlight.cornerCurve = .continuous
        trayHighlight.cornerRadius = 10
        trayHighlight.cornerCurve = .continuous
        trayCard.cornerRadius = 14
        trayCard.cornerCurve = .continuous
        trayCard.borderWidth = 1
        trayCard.shadowOpacity = 0.25
        trayCard.shadowRadius = 14
        trayCard.shadowOffset = CGSize(width: 0, height: -4)
        trayLayers.isHidden = true
        trayLayers.addSublayer(trayCard)
        trayLayers.addSublayer(trayHighlight)
        clip.masksToBounds = true
        clip.addSublayer(highlight)
        clip.addSublayer(cellLayers)
        root.addSublayer(clip)
        root.addSublayer(trayLayers)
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
            for selection in [highlight, trayHighlight] {
                selection.backgroundColor = wash
                selection.borderColor = QuicklyStyle.highlight.cgColor
                selection.borderWidth = 1.5
            }
            for header in headerLayers { header.foregroundColor = QuicklyStyle.muted.cgColor }
            trayCard.backgroundColor = QuicklyStyle.surface.cgColor
            trayCard.borderColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
        }
    }

    /// Layers count from the bottom left.
    private func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    func show(_ cells: [Cell], headers: [Header], topInset: CGFloat, selected: CGRect?, tray: Tray?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The same coordinates as the view, with the top cut off.
        let open = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - topInset)
        if clip.frame != open { clip.frame = open }
        if let selected {
            highlight.frame = flipped(selected.insetBy(dx: 3, dy: 2))
            highlight.isHidden = false
        } else {
            highlight.isHidden = true
        }
        place(cells, in: &pool, parent: cellLayers)
        place(headers)
        if let tray {
            trayLayers.isHidden = false
            trayCard.frame = flipped(tray.card)
            trayHighlight.frame = flipped(tray.selected.insetBy(dx: 3, dy: 2))
            place(tray.cells, in: &trayPool, parent: trayLayers)
        } else {
            trayLayers.isHidden = true
        }
        CATransaction.commit()
        if let tray, let cell = tray.springsFrom { spring(from: flipped(cell)) }
    }

    /// The tray grows out of the emoji it belongs to. It's in place for
    /// clicks and arrow keys from the first frame.
    private func spring(from cell: CGRect) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let small = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(cell.midX, cell.midY, 0), 0.55, 0.55, 1),
                                           -cell.midX, -cell.midY, 0)
        let grow = CASpringAnimation(keyPath: "sublayerTransform")
        grow.fromValue = small
        grow.toValue = CATransform3DIdentity
        grow.stiffness = 620
        grow.damping = 34
        grow.duration = grow.settlingDuration
        trayLayers.add(grow, forKey: "grow")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.09
        trayLayers.add(fade, forKey: "fade")
    }

    private func place(_ headers: [Header]) {
        let scale = window?.backingScaleFactor ?? 2
        while headerLayers.count < headers.count {
            let layer = CATextLayer()
            layer.font = NSFont.instrument(ofSize: 12, weight: .semibold)
            layer.fontSize = 12
            layer.contentsScale = scale
            effectiveAppearance.performAsCurrentDrawingAppearance { layer.foregroundColor = QuicklyStyle.muted.cgColor }
            self.layer?.insertSublayer(layer, below: trayLayers)
            headerLayers.append(layer)
        }
        for (layer, header) in zip(headerLayers, headers) {
            layer.isHidden = header.y >= bounds.height || header.y <= -EmojiGridView.headerHeight
            guard !layer.isHidden else { continue }
            if layer.string as? String != header.title { layer.string = header.title }
            layer.frame = flipped(CGRect(x: 9, y: header.y + 8, width: bounds.width - 18, height: 16))
        }
        for layer in headerLayers.dropFirst(headers.count) where !layer.isHidden { layer.isHidden = true }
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

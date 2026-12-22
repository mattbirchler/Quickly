import AppKit
import QuicklyKit

/// The clipboard history: what was copied, with where and when under it, and
/// a line of keys at the bottom. It draws only the rows on screen, so a long
/// history costs the same as a short one.
final class ClipboardView: NSView {
    static let rowHeight: CGFloat = 49
    static let visibleRows = 7
    static let topPadding: CGFloat = 5
    static let barHeight: CGFloat = 34
    static let height = topPadding + CGFloat(visibleRows) * rowHeight + barHeight

    private(set) var clips: [Clip] = []
    private(set) var selection = 0
    private var query = ""
    private var scroll: CGFloat = 0
    private var hoverEnabled = false
    private(set) var isPreviewing = false

    private let bar = KeyBar()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let previewText = NSTextView()
    private let previewScroller = NSScrollView()
    /// Laid out once per showing, since the times go out of date.
    private var lines: [UUID: (title: TextLine, detail: TextLine)] = [:]
    private var elements: [DrawnElement]?

    /// What Return does, for the hint: "Paste" or "Copy".
    var pickLabel = "Paste"
    var onPick: ((Clip, _ plain: Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        message.font = .instrument(ofSize: 13)
        message.textColor = QuicklyStyle.muted
        message.alignment = .center
        addSubview(message)
        previewText.isEditable = false
        previewText.isSelectable = false
        previewText.drawsBackground = false
        previewText.textContainerInset = NSSize(width: 18, height: 14)
        previewText.isVerticallyResizable = true
        previewText.autoresizingMask = .width
        previewText.textContainer?.widthTracksTextView = true
        previewScroller.documentView = previewText
        previewScroller.drawsBackground = false
        previewScroller.hasVerticalScroller = true
        previewScroller.scrollerStyle = .overlay
        previewScroller.isHidden = true
        addSubview(previewScroller)
        addSubview(bar)
        ClipPictures.shared.onUpdate = { [weak self] in
            guard let self, !isHidden else { return }
            needsDisplay = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // Clicks and scrolling land here, except in a long preview, which scrolls itself.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return isPreviewing && hit.isDescendant(of: previewScroller) ? hit : self
    }

    private var listRect: NSRect {
        NSRect(x: 0, y: Self.topPadding, width: bounds.width, height: CGFloat(Self.visibleRows) * Self.rowHeight)
    }

    override func layout() {
        super.layout()
        let list = listRect
        bar.frame = NSRect(x: 0, y: list.maxY, width: bounds.width, height: Self.barHeight)
        previewScroller.frame = list
        message.frame = NSRect(x: 90, y: list.midY - 22, width: list.width - 180, height: 44)
    }

    var selectedClip: Clip? { clips.indices.contains(selection) ? clips[selection] : nil }

    /// - Parameter keeping: stay on the clip that was selected, for a list that changed by itself.
    func show(_ clips: [Clip], query: String, keeping: Bool = false) {
        let old = selectedClip?.id, oldPosition = selection
        self.clips = clips
        self.query = query
        lines = [:]
        hoverEnabled = false
        if keeping {
            // A deleted clip leaves the selection on the one that took its place.
            selection = clips.firstIndex { $0.id == old } ?? min(oldPosition, max(0, clips.count - 1))
            reveal()
        } else {
            selection = 0
            scroll = 0
        }
        if !keeping || clips.isEmpty { setPreviewing(false) }
        if selectedClip?.id != old, isPreviewing { fillPreview() }
        refresh()
        if clips.isEmpty { Spoken.say(message.stringValue, in: self, afterTyping: true) } else if !keeping { speakSelection(afterTyping: true) }
    }

    func applyTheme() {
        message.textColor = QuicklyStyle.muted
        Self.symbols = [:]
        lines = [:]
        if isPreviewing { fillPreview() }
        refresh()
        bar.needsDisplay = true
    }

    private func refresh() {
        elements = nil
        needsDisplay = true
        let store = ClipboardStore.shared
        message.isHidden = !clips.isEmpty
        if clips.isEmpty {
            message.stringValue = !store.enabled ? "Clipboard history is off. You can turn it on in Settings."
                : store.isDenied ? "Quickly isn’t allowed to read the clipboard. You can change that in System Settings, under Privacy & Security."
                : !query.isEmpty ? "Nothing you copied matches “\(query)”"
                : store.isLoaded ? "Nothing here yet. Copy something and it’ll show up." : ""
        }
        var keys: [String] = []
        if let clip = selectedClip {
            keys = ["⌘K Actions", isPreviewing ? "esc Back" : query.isEmpty ? "space Preview" : "⌘Y Preview"]
            if clip.rich != nil { keys.append("⌥↩ Plain text") }
            keys.append("↩ " + pickLabel)
        }
        let count = clips.count == 1 ? "1 item" : "\(clips.count) items"
        bar.show(name: clips.isEmpty ? "" : isPreviewing ? detail(clips[selection]) : count, keys: keys)
    }

    // MARK: Moving

    func move(by delta: Int) {
        guard !clips.isEmpty else { return }
        select(min(max(selection + delta, 0), clips.count - 1))
    }

    private func select(_ index: Int) {
        guard clips.indices.contains(index), index != selection else { return }
        selection = index
        reveal()
        if isPreviewing { fillPreview() }
        refresh()
        speakSelection()
    }

    private func reveal() {
        let top = CGFloat(selection) * Self.rowHeight, visible = listRect.height
        if top < scroll { scroll = top }
        if top + Self.rowHeight > scroll + visible { scroll = top + Self.rowHeight - visible }
        scroll = min(scroll, scrollLimit)
    }

    private var scrollLimit: CGFloat { max(0, CGFloat(clips.count) * Self.rowHeight - listRect.height) }

    func activate(plain: Bool) {
        if let clip = selectedClip { onPick?(clip, plain) }
    }

    // MARK: Preview

    func togglePreview() {
        guard selectedClip != nil else { return }
        setPreviewing(!isPreviewing)
        refresh()
    }

    func closePreview() {
        setPreviewing(false)
        refresh()
    }

    private func setPreviewing(_ on: Bool) {
        isPreviewing = on
        if on { fillPreview() } else {
            previewScroller.isHidden = true
            previewText.string = ""
        }
    }

    private func fillPreview() {
        guard let clip = selectedClip else { return }
        // A picture is drawn by this view. Everything else is text.
        previewScroller.isHidden = clip.kind == .image
        guard clip.kind != .image else { return }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        let long = clip.text.utf8.count > 100_000
        previewText.textStorage?.setAttributedString(NSAttributedString(
            string: long ? String(clip.text.prefix(100_000)) + "…" : clip.text,
            attributes: [.font: NSFont.instrument(ofSize: 14), .foregroundColor: QuicklyStyle.text, .paragraphStyle: style]))
        previewScroller.contentView.scroll(to: .zero)
        previewScroller.reflectScrolledClipView(previewScroller.contentView)
        Spoken.say(String(clip.text.prefix(500)), in: self)
    }

    // MARK: Drawing

    private static let titleFont = NSFont.instrument(ofSize: 14, weight: .medium)
    private static let detailFont = NSFont.instrument(ofSize: 11.5)
    private static let hintFont = NSFont.instrument(ofSize: 12, weight: .medium)
    private static let hints = (["↩"] + (1...9).map { "⌘\($0)" }).map {
        TextLine(NSAttributedString(string: $0, attributes: [.font: hintFont]))
    }

    private func detail(_ clip: Clip) -> String {
        let age = Date().timeIntervalSince(clip.copiedAt)
        let time = age < 60 ? "Just now" : clip.copiedAt.formatted(.relative(presentation: .named))
        return ([clip.source?.name, time] + (clip.kind == .image ? [clip.bytes.formatted(.byteCount(style: .file))] : []))
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func line(_ clip: Clip) -> (title: TextLine, detail: TextLine) {
        if let line = lines[clip.id] { return line }
        let line = (TextLine(NSAttributedString(string: clip.title, attributes: [.font: Self.titleFont])),
                    TextLine(NSAttributedString(string: detail(clip), attributes: [.font: Self.detailFont])))
        lines[clip.id] = line
        return line
    }

    /// Making a symbol costs a few milliseconds, so each is made once per theme.
    private static var symbols: [Clip.Kind: NSImage] = [:]

    private static func symbol(_ kind: Clip.Kind) -> NSImage? {
        if let image = symbols[kind] { return image }
        let name = switch kind {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium).applying(.init(paletteColors: [QuicklyStyle.muted])))
        symbols[kind] = image
        return image
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, !clips.isEmpty else { return }
        let list = listRect
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: list)
        if isPreviewing {
            if let clip = selectedClip, clip.kind == .image, let image = ClipPictures.shared.preview(clip) {
                let room = list.insetBy(dx: 22, dy: 14)
                // A small picture stays its own size.
                let size = NSSize(width: max(1, clip.width), height: max(1, clip.height)), scale = min(1, room.width / size.width, room.height / size.height)
                let fit = NSSize(width: size.width * scale, height: size.height * scale)
                draw(image, in: NSRect(x: room.midX - fit.width / 2, y: room.midY - fit.height / 2, width: fit.width, height: fit.height), context)
            }
            return
        }
        let first = max(0, Int(scroll / Self.rowHeight))
        let last = min(clips.count - 1, Int((scroll + list.height - 1) / Self.rowHeight))
        var icons: [String] = []
        for index in first...max(first, last) {
            let clip = clips[index], frame = rowFrame(index), line = line(clip)
            if index == selection {
                QuicklyStyle.selected.setFill()
                let radius = (ThemeStore.shared.style.radius * 0.45).rounded()
                NSBezierPath(roundedRect: frame.insetBy(dx: 10, dy: 1), xRadius: radius, yRadius: radius).fill()
            }
            drawTile(clip, in: NSRect(x: 21, y: frame.midY - 17, width: 34, height: 34), context)
            var right = bounds.width - 22
            if index == selection {
                Self.hints[0].draw(in: context, rightEdge: right, midY: frame.midY, color: QuicklyStyle.highlight.cgColor)
            } else if index < 9 {
                Self.hints[index + 1].draw(in: context, rightEdge: right, midY: frame.midY, color: QuicklyStyle.muted.cgColor)
            }
            right -= 40
            line.title.draw(in: context, x: 67, midY: frame.midY - 9, maxWidth: right - 67, color: QuicklyStyle.text.cgColor)
            var left: CGFloat = 67
            if let path = clip.source?.path {
                if let icon = IconCache.shared.image(for: path) {
                    draw(icon, in: NSRect(x: left, y: frame.midY + 3, width: 14, height: 14), context)
                    left += 19
                } else { icons.append(path) }
            }
            line.detail.draw(in: context, x: left, midY: frame.midY + 10, maxWidth: right - left, color: QuicklyStyle.muted.cgColor)
        }
        if !icons.isEmpty { IconCache.shared.warm(icons) }
    }

    private func drawTile(_ clip: Clip, in rect: NSRect, _ context: CGContext) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        QuicklyStyle.text.withAlphaComponent(0.065).setFill()
        shape.fill()
        if clip.kind == .image, let image = ClipPictures.shared.thumbnail(clip) {
            context.saveGState()
            shape.addClip()
            let scale = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
            let size = NSSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            draw(image, in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height), context)
            context.restoreGState()
        } else if let symbol = Self.symbol(clip.kind) {
            symbol.draw(in: NSRect(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2,
                                   width: symbol.size.width, height: symbol.size.height))
        }
    }

    /// The view is flipped, so a picture has to be flipped back.
    private func draw(_ image: CGImage, in rect: NSRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: rect.minX, y: 0, width: rect.width, height: rect.height))
        context.restoreGState()
    }

    private func rowFrame(_ index: Int) -> NSRect {
        NSRect(x: 0, y: Self.topPadding + CGFloat(index) * Self.rowHeight - scroll, width: bounds.width, height: Self.rowHeight)
    }

    // MARK: Accessibility

    private func spoken(_ clip: Clip) -> String { "\(clip.title), \(clip.kind.rawValue), \(detail(clip))" }

    private func speakSelection(afterTyping: Bool = false) {
        guard Spoken.isOn, !isHiddenOrHasHiddenAncestor, let clip = selectedClip else { return }
        if !isPreviewing { Spoken.say(spoken(clip), in: self, afterTyping: afterTyping) }
        NSAccessibility.post(element: self, notification: afterTyping ? .layoutChanged : .selectedChildrenChanged)
    }

    private func rowElements() -> [DrawnElement] {
        if let elements { return elements }
        guard !clips.isEmpty, !isPreviewing else { return [] }
        let first = max(0, Int(scroll / Self.rowHeight)), last = min(clips.count - 1, first + Self.visibleRows)
        let made = (first...max(first, last)).map { index in
            let clip = clips[index]
            return DrawnElement(in: self, label: spoken(clip),
                                frame: { [weak self] in self.map { $0.screenRect($0.rowFrame(index)) } ?? .zero },
                                selected: { [weak self] in self?.selection == index },
                                press: { [weak self] in self?.onPick?(clip, false) })
        }
        elements = made
        return made
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { "Clipboard history" }
    override func accessibilityChildren() -> [Any]? {
        if isPreviewing, !previewScroller.isHidden { return [previewScroller] }
        return clips.isEmpty ? [message] : rowElements()
    }
    override func accessibilitySelectedChildren() -> [Any]? { rowElements().filter { $0.isAccessibilitySelected() } }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    private func index(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        guard !isPreviewing, listRect.contains(point) else { return nil }
        let index = Int((point.y - Self.topPadding + scroll) / Self.rowHeight)
        return clips.indices.contains(index) ? index : nil
    }

    override func mouseMoved(with event: NSEvent) {
        // Rows sliding under a still pointer don't change the selection.
        guard hoverEnabled else {
            hoverEnabled = true
            return
        }
        if let index = index(at: event), index != selection {
            selection = index
            refresh()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let index = index(at: event) else { return }
        selection = index
        activate(plain: event.modifierFlags.contains(.option))
    }

    override func scrollWheel(with event: NSEvent) {
        guard !isPreviewing else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * Self.rowHeight
        let moved = (min(max(scroll - delta, 0), scrollLimit) * 2).rounded() / 2
        guard moved != scroll else { return }
        scroll = moved
        hoverEnabled = false
        elements = nil
        needsDisplay = true
    }
}

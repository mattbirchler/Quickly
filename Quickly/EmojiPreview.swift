import AppKit
import QuartzCore
import QuicklyKit

/// A closer look at the selected emoji: big enough to tell it from its
/// neighbors, with its name, the words that find it, and the keys that act
/// on it.
final class EmojiPreview: NSView {
    static let height: CGFloat = 66
    private static let nameFont = NSFont.instrument(ofSize: 14, weight: .semibold)
    private static let wordFont = NSFont.instrument(ofSize: 12, weight: .regular)

    struct Content {
        let picture: String
        let name: String
        /// Words that matched the search are marked.
        let words: [(word: String, isMatch: Bool)]
        let keys: [String]
    }

    private var content: Content?
    /// Words come back again and again while typing, so they're only typeset once.
    private static var words: [String: TextLine] = [:]
    private let picture = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        picture.contentsGravity = .resizeAspect
        layer?.addSublayer(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private static func line(_ word: String) -> TextLine {
        if let line = words[word] { return line }
        if words.count > 600 { words.removeAll() }
        let line = TextLine(NSAttributedString(string: word, attributes: [.font: wordFont]))
        words[word] = line
        return line
    }

    func show(_ new: Content?) {
        if let new, let content, new.picture == content.picture, new.name == content.name, new.keys == content.keys,
           new.words.elementsEqual(content.words, by: ==) { return }
        if new == nil, content == nil { return }
        content = new
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = new.flatMap { EmojiPictures.shared.large($0.picture) }
        CATransaction.commit()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = EmojiPictures.largeSide
        picture.frame = CGRect(x: 22, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        guard let content else { return }
        let right = KeyBar.draw(content.keys, in: context, rightEdge: bounds.width - 22, midY: bounds.midY)
        let left: CGFloat = 22 + EmojiPictures.largeSide + 14
        let nameY = content.words.isEmpty ? bounds.midY : bounds.midY - 10
        TextLine(NSAttributedString(string: content.name, attributes: [.font: Self.nameFont]))
            .draw(in: context, x: left, midY: nameY, maxWidth: right - left, color: QuicklyStyle.text.cgColor)
        var x = left
        for (index, word) in content.words.enumerated() {
            let isLast = index == content.words.count - 1
            let line = Self.line(word.word + (word.isMatch || isLast ? "" : ","))
            // Whole words only: half of one says nothing.
            guard x + line.width + 8 <= right else { break }
            if word.isMatch {
                let mark = NSRect(x: x, y: bounds.midY + 2, width: line.width + 10, height: 18)
                QuicklyStyle.selected.setFill()
                NSBezierPath(roundedRect: mark, xRadius: 5, yRadius: 5).fill()
                line.draw(in: context, x: x + 5, midY: mark.midY, maxWidth: line.width, color: QuicklyStyle.text.cgColor)
                x = mark.maxX + 6
            } else {
                line.draw(in: context, x: x, midY: bounds.midY + 11, maxWidth: line.width, color: QuicklyStyle.muted.cgColor)
                x += line.width + 4
            }
        }
    }
}

/// The row of section icons under the grid. While searching it says how many
/// matched, and what was searched for when that isn't what was typed.
final class EmojiStrip: NSView {
    static let height: CGFloat = 42
    private static let iconSide: CGFloat = 20
    private static let noteFont = NSFont.instrument(ofSize: 12, weight: .regular)
    private static let showingFont = NSFont.instrument(ofSize: 12, weight: .semibold)

    private var kinds: [EmojiSection.Kind] = []
    private var current = -1
    private var note = ""
    private var showing: String?
    private let icons = CALayer()
    private let underline = CALayer()
    /// A color with the symbol for a mask, so a change of color draws nothing.
    private var tiles: [CALayer] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(icons)
        icons.addSublayer(underline)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    static func symbol(_ kind: EmojiSection.Kind) -> String {
        switch kind {
        case .frequent: "clock"
        case .smileys: "face.smiling"
        case .people: "person"
        case .nature: "leaf"
        case .food: "fork.knife"
        case .travel: "car"
        case .activities: "basketball"
        case .objects: "lightbulb"
        case .symbols: "number"
        case .flags: "flag"
        }
    }

    /// How an icon holds itself while its section is the one showing. Small
    /// moves that say what it is: a leaf leans, a ball rolls, a car pulls ahead.
    private static func pose(_ kind: EmojiSection.Kind) -> CATransform3D {
        let (x, y, degrees): (CGFloat, CGFloat, CGFloat) = switch kind {
        case .frequent: (0, 0, 30)
        case .smileys: (0, 0, 12)
        case .people: (0, -1.5, 0)
        case .nature: (0, 0, -16)
        case .food: (0, -1.5, 0)
        case .travel: (2, 0, 0)
        case .activities: (1, 0, 50)
        case .objects: (0, -1.5, 0)
        case .symbols: (0, 0, 10)
        case .flags: (0, 0, -10)
        }
        let turned = CATransform3DRotate(CATransform3DMakeTranslation(x, y, 0), degrees * .pi / 180, 0, 0, 1)
        return CATransform3DScale(turned, 1.12, 1.12, 1)
    }

    func iconRect(_ index: Int) -> NSRect {
        let width = (bounds.width - EmojiGridView.sidePadding * 2) / CGFloat(max(1, kinds.count))
        return NSRect(x: EmojiGridView.sidePadding + CGFloat(index) * width, y: 0, width: width, height: bounds.height)
    }

    func show(_ kinds: [EmojiSection.Kind], current: Int) {
        let isNew = kinds != self.kinds || icons.isHidden
        guard isNew || current != self.current else { return }
        let before = self.current
        self.current = current
        if kinds != self.kinds {
            self.kinds = kinds
            makeTiles()
        }
        if isNew {
            note = ""
            showing = nil
            icons.isHidden = false
            needsDisplay = true
        }
        place()
        // Moves only when the section changes, never on opening.
        if !isNew, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for index in [before, current] where tiles.indices.contains(index) { spring(tiles[index], from: index == before ? Self.pose(kinds[index]) : CATransform3DIdentity) }
        }
    }

    func show(note: String, showing: String?) {
        guard note != self.note || showing != self.showing || !icons.isHidden else { return }
        self.note = note
        self.showing = showing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icons.isHidden = true
        CATransaction.commit()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        place()
    }

    func updateColors() {
        needsDisplay = true
        place()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    /// In dark mode macOS fills some symbols in, such as the smiley. These are
    /// only masks, so they're always drawn as they look in light mode.
    private static func outline(_ image: NSImage, scale: CGFloat) -> CGImage? {
        var picture: CGImage?
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            var rect = NSRect(origin: .zero, size: image.size)
            picture = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
        }
        return picture
    }

    private func makeTiles() {
        tiles.forEach { $0.removeFromSuperlayer() }
        let scale = window?.backingScaleFactor ?? 2
        tiles = kinds.map { kind in
            let tile = CALayer()
            let mask = CALayer()
            let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            if let image = NSImage(systemSymbolName: Self.symbol(kind), accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                mask.contents = Self.outline(image, scale: scale)
                mask.contentsScale = scale
                mask.contentsGravity = .center
            }
            mask.frame = CGRect(x: 0, y: 0, width: Self.iconSide + 4, height: Self.iconSide + 4)
            tile.bounds = mask.frame
            tile.mask = mask
            icons.addSublayer(tile)
            return tile
        }
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icons.frame = bounds
        effectiveAppearance.performAsCurrentDrawingAppearance {
            underline.backgroundColor = QuicklyStyle.highlight.cgColor
            for (index, tile) in tiles.enumerated() {
                let rect = iconRect(index)
                tile.position = CGPoint(x: rect.midX.rounded(), y: rect.midY.rounded())
                tile.transform = index == current ? Self.pose(kinds[index]) : CATransform3DIdentity
                tile.backgroundColor = (index == current ? QuicklyStyle.highlight : QuicklyStyle.muted).cgColor
            }
        }
        // The line jumps rather than slides: Tab can be held down.
        let rect = iconRect(max(0, current))
        underline.frame = CGRect(x: rect.midX - 14, y: 0, width: 28, height: 2)
        CATransaction.commit()
    }

    private func spring(_ tile: CALayer, from: CATransform3D) {
        let motion = CASpringAnimation(keyPath: "transform")
        motion.fromValue = from
        motion.toValue = tile.transform
        motion.stiffness = 520
        motion.damping = 21
        motion.duration = motion.settlingDuration
        tile.add(motion, forKey: "pose")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        guard icons.isHidden, !note.isEmpty else { return }
        var x: CGFloat = 22
        if let showing {
            for (text, font, color) in [("Showing ", Self.noteFont, QuicklyStyle.muted), (showing, Self.showingFont, QuicklyStyle.text),
                                        ("   ", Self.noteFont, QuicklyStyle.muted)] {
                let line = TextLine(NSAttributedString(string: text, attributes: [.font: font]))
                line.draw(in: context, x: x, midY: bounds.midY, maxWidth: bounds.width - x - 22, color: color.cgColor)
                x += line.width
            }
        }
        TextLine(NSAttributedString(string: note, attributes: [.font: Self.noteFont]))
            .draw(in: context, x: x, midY: bounds.midY, maxWidth: bounds.width - x - 22, color: QuicklyStyle.muted.cgColor)
    }
}

/// The picked emoji flies off the grid to where it's being pasted. It has a
/// clear window of its own over the display, since the picker's is already
/// gone. When the place isn't known nothing plays: an emoji fading where the
/// picker was only draws the eye away from the text.
enum EmojiLift {
    private static var window: NSPanel?
    private static var plays = 0
    /// How long after a pick the flight can still start. Later than this the
    /// emoji has long been pasted.
    static let patience: CFTimeInterval = 0.15

    /// - Returns: the window's number, for taking pictures of it. 0 when nothing plays.
    @discardableResult
    static func fly(_ emoji: String, from place: NSRect, to caret: NSRect) -> Int {
        // The window shows on one display, so a flight to another would vanish at the edge.
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !place.isEmpty,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: place.midX, y: place.midY)) })?.frame,
              screen.contains(NSPoint(x: caret.minX, y: caret.midY)),
              let image = EmojiPictures.shared.large(emoji) else { return 0 }
        let window = window ?? makeWindow()
        self.window = window
        window.setFrame(screen, display: false)
        guard let root = window.contentView?.layer else { return 0 }
        let start = CGPoint(x: place.midX - screen.minX, y: place.midY - screen.minY)
        let flight = EmojiFlight(from: start, to: caret.offsetBy(dx: -screen.minX, dy: -screen.minY))
        plays += 1
        let play = plays

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                guard plays == play else { return }
                window.orderOut(nil)
                root.sublayers = nil
            }
        }
        root.sublayers = nil
        let layer = CALayer()
        layer.contents = image
        layer.bounds = CGRect(x: 0, y: 0, width: EmojiPictures.largeSide, height: EmojiPictures.largeSide)
        layer.position = start
        layer.opacity = 0
        root.addSublayer(layer)

        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: flight.end, control: flight.bend)
        let travel = CAKeyframeAnimation(keyPath: "position")
        travel.path = path
        travel.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.2, 1)
        // From the size it was in the grid, it pops on the way out, then shrinks to the size of the text.
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [EmojiPictures.fontSize / EmojiPictures.largeSize, 1.25, flight.size / EmojiPictures.largeSize]
        scale.keyTimes = [0, 0.3, 1]
        scale.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        // The pasted one is there by now, so this one melts into it.
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.8, 1]
        let group = CAAnimationGroup()
        group.animations = [travel, scale, fade]
        group.duration = flight.duration
        layer.add(group, forKey: "flight")
        window.orderFrontRegardless()
        CATransaction.commit()
        return window.windowNumber
    }

    private static func makeWindow() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        panel.contentView = view
        return panel
    }
}

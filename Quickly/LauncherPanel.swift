import AppKit

/// The launcher's window: borderless, floating over everything, and
/// non-activating, so the app in front stays in front (and keeps its own
/// focus) until something is picked.
final class LauncherPanel: NSPanel {
    var onPin: (() -> Void)?
    var onHome: (() -> Void)?
    var onDictate: (() -> Void)?
    var onResignKey: (() -> Void)?
    /// Space with nothing typed, and Command-Y. True when it was used.
    var onPreview: ((_ isSpace: Bool) -> Bool)?
    /// Command-1 through Command-9.
    var onQuickPick: ((Int) -> Void)?
    /// Command-Return.
    var onAsk: (() -> Void)?
    /// When the last key press happened, for timing.
    private(set) var lastKeyDown: TimeInterval = 0

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 680, height: 60),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        // The square system shadow would show around the rounded glass;
        // ShadowView draws one that fits.
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            lastKeyDown = event.timestamp
            if event.keyCode == 49, !event.isARepeat, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
               onPreview?(true) == true { return }
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.subtracting(.capsLock) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "p":
                if !event.isARepeat { onPin?() }
                return true
            case ",": onHome?(); return true
            case "y":
                if event.isARepeat || onPreview?(false) == true { return true }
            case "d":
                if !event.isARepeat { onDictate?() }
                return true
            default: break
            }
        }
        if flags == .command, let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit) {
            onQuickPick?(digit - 1)
            return true
        }
        if flags == .command, event.keyCode == 36 {
            onAsk?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

/// The text field. A stock NSTextField, so typing, selection, input methods
/// and VoiceOver all behave the way they do everywhere else.
final class QueryField: NSTextField {
    static var textFont: NSFont { ThemeStore.shared.style.queryFont }
    /// A little smaller: fixed-width letters run wide.
    static let terminalFont = NSFont.monospacedSystemFont(ofSize: 21, weight: .regular)

    init() {
        super.init(frame: .zero)
        isBezeled = false
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        font = Self.textFont
        textColor = QuicklyStyle.text
        usesSingleLineMode = true
        lineBreakMode = .byClipping
        cell?.isScrollable = true
        cell?.wraps = false
        setAccessibilityLabel("Quickly")
    }

    static func placeholder(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: textFont, .foregroundColor: QuicklyStyle.muted])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// What Quickly would add to the typed text, drawn after it in a quieter
/// color: the rest of a name, an answer, or a value a skill is missing.
final class QueryGhost: NSView {
    private var text = NSAttributedString()
    private var start: CGFloat = 0
    /// Where the typed line's top edge is, when the editor could say.
    private var top: CGFloat?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// - Parameters:
    ///   - typed: what's in the field. The addition is drawn where it ends.
    ///   - key: the key that takes the addition, shown small after it.
    func show(_ addition: String, after typed: String, key: String = "", in editor: NSTextView? = nil) {
        let font = QueryField.textFont
        // The addition sits on the same line as the typed text, so it takes its place from that line.
        top = nil
        if let editor, let layout = editor.textLayoutManager {
            layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment in
                let line = fragment.layoutFragmentFrame.minY + (fragment.textLineFragments.first?.typographicBounds.minY ?? 0)
                self.top = self.convert(NSPoint(x: 0, y: editor.textContainerOrigin.y + line), from: editor).y
                return false
            }
        }
        let end = NSAttributedString(string: "|", attributes: [.font: font]).size().width
        start = 3 + NSAttributedString(string: typed + "|", attributes: [.font: font]).size().width - end
        let line = NSMutableAttributedString(string: addition, attributes: [.font: font, .foregroundColor: QuicklyStyle.muted])
        if !key.isEmpty {
            line.append(NSAttributedString(string: "  " + key, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: QuicklyStyle.muted.withAlphaComponent(0.7),
                .baselineOffset: 3,
            ]))
        }
        // Text that runs past the field scrolls, and the addition has nowhere to go.
        text = start + line.size().width <= bounds.width - 2 ? line : NSAttributedString()
        needsDisplay = true
    }

    func clear() {
        guard text.length > 0 else { return }
        text = NSAttributedString()
        needsDisplay = true
    }

    var isShowing: Bool { text.length > 0 }

    override func draw(_ dirtyRect: NSRect) {
        guard text.length > 0 else { return }
        let height = NSAttributedString(string: "A", attributes: [.font: QueryField.textFont]).size().height
        text.draw(at: NSPoint(x: start, y: top ?? ((bounds.height - height) / 2).rounded()))
    }
}

/// The field editor can retain a previous session's placeholder when the
/// launcher switches modes. Keep the prompt beside the editor and let all
/// pointer and accessibility interaction pass through to the actual field.
final class QueryPrompt: NSView {
    var text = NSAttributedString() { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let y = ((bounds.height - text.size().height) / 2).rounded()
        text.draw(at: NSPoint(x: 3, y: y))
    }
}

final class LauncherActionsButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        let fill = QuicklyStyle.text.withAlphaComponent(0.065)
        if let finish = ThemeStore.shared.style.finish(for: effectiveAppearance) {
            finish.drawKey(path, fill: fill)
        } else {
            fill.setFill()
            path.fill()
        }
        super.draw(dirtyRect)
    }
}

/// A local shortcut that stays visible while typing. Clicking it should
/// leave the insertion point and selected text in the field editor.
final class VoiceButton: NSButton {
    private var listening = false
    override var acceptsFirstResponder: Bool { false }

    func display(_ phase: Dictation.Phase, progress: String?, held: Bool) {
        let (symbol, caption, help): (String, String, String) = switch phase {
        case .idle: ("mic", "⌘D", "Dictate into Quickly")
        case .authorizing: ("mic", "Microphone…", "Waiting for microphone access")
        case .preparing: ("waveform", progress ?? "Preparing…", "Cancel dictation")
        case .listening: ("stop.circle.fill", held ? "Release to finish" : "Listening   ⌘D", "Stop and insert text")
        case .decoding: ("waveform", "Transcribing…", "Cancel dictation")
        }
        isBordered = false
        imagePosition = .imageLeading
        imageHugsTitle = true
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        listening = phase == .listening
        let ink = listening ? QuicklyStyle.surface : QuicklyStyle.highlight
        contentTintColor = ink
        attributedTitle = NSAttributedString(string: " " + caption, attributes: [
            .font: NSFont.instrument(ofSize: 13, weight: .medium), .foregroundColor: ink
        ])
        toolTip = help + " (⌘D)"
        setAccessibilityLabel(toolTip)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let opacity: CGFloat = listening ? (isHighlighted ? 0.87 : 1) : (isHighlighted ? 0.17 : 0.085)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)
        let fill = QuicklyStyle.highlight.withAlphaComponent(opacity)
        if !listening, let finish = ThemeStore.shared.style.finish(for: effectiveAppearance) {
            finish.drawKey(path, fill: fill)
        } else {
            fill.setFill()
            path.fill()
            QuicklyStyle.text.withAlphaComponent(0.15).setStroke()
            path.stroke()
        }
        super.draw(dirtyRect)
    }
}

/// The most recent microphone levels grow out from the center of the
/// launcher. Only the normalised levels are held here, never speech.
final class VoiceWaveform: NSView {
    private var levels = [CGFloat](repeating: 0, count: 48)

    func reset() {
        levels = Array(repeating: 0, count: levels.count)
        needsDisplay = true
    }

    func append(_ sample: Float) {
        levels.removeLast()
        levels.insert(CGFloat(sample) * 0.7 + levels[0] * 0.3, at: 0)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let step = bounds.width / CGFloat(levels.count * 2)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (index, sample) in levels.enumerated() {
            let fraction = CGFloat(index) / CGFloat(levels.count)
            let amplitude = still ? 0.32 + 0.24 * cos(fraction * 18) : sample
            let height = 4 + amplitude * (bounds.height - 28) * (1 - fraction)
            QuicklyStyle.highlight.withAlphaComponent(0.93 - fraction * 0.65).setFill()
            for sign: CGFloat in [-1, 1] {
                let x = bounds.midX + sign * (CGFloat(index) + 0.5) * step
                let bar = NSRect(x: x - 1.8, y: bounds.midY - height / 2, width: 3.6, height: height)
                NSBezierPath(roundedRect: bar, xRadius: 1.8, yRadius: 1.8).fill()
            }
        }
    }
}

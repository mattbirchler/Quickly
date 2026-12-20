import AppKit

/// The launcher's window: borderless, floating over everything, and
/// non-activating, so the app in front stays in front (and keeps its own
/// focus) until something is picked.
final class LauncherPanel: NSPanel {
    var onPin: (() -> Void)?
    var onHome: (() -> Void)?
    var onDictate: (() -> Void)?
    var onResignKey: (() -> Void)?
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
        if event.type == .keyDown { lastKeyDown = event.timestamp }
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
        placeholderAttributedString = Self.placeholder("Search or calculate")
        setAccessibilityLabel("Quickly")
    }

    static func placeholder(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: textFont, .foregroundColor: QuicklyStyle.muted])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A local shortcut that stays visible while typing. Clicking it should
/// leave the insertion point and selected text in the field editor.
final class VoiceButton: NSButton {
    private var listening = false
    override var acceptsFirstResponder: Bool { false }

    func display(_ phase: Dictation.Phase, progress: String?, held: Bool) {
        let (symbol, caption, help): (String, String, String) = switch phase {
        case .idle: ("mic.fill", "⌘D", "Dictate into Quickly")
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
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: ink
        ])
        toolTip = help + " (⌘D)"
        setAccessibilityLabel(toolTip)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let opacity: CGFloat = listening ? (isHighlighted ? 0.87 : 1) : (isHighlighted ? 0.17 : 0.085)
        QuicklyStyle.highlight.withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        super.draw(dirtyRect)
    }
}

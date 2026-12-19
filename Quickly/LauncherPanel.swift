import AppKit

/// The launcher's window: borderless, floating over everything, and
/// non-activating, so the app in front stays in front (and keeps its own
/// focus) until something is picked.
final class LauncherPanel: NSPanel {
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
    static let textFont = NSFont.systemFont(ofSize: 23, weight: .regular)

    init() {
        super.init(frame: .zero)
        isBezeled = false
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        font = Self.textFont
        textColor = .labelColor
        usesSingleLineMode = true
        lineBreakMode = .byClipping
        cell?.isScrollable = true
        cell?.wraps = false
        placeholderAttributedString = Self.placeholder("Search or calculate")
        setAccessibilityLabel("Quickly")
    }

    static func placeholder(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: textFont, .foregroundColor: NSColor.tertiaryLabelColor])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

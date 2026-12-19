import AppKit
import Carbon.HIToolbox
import QuartzCore

/// A short message at the top of the screen.
struct Toast {
    /// An SF Symbol name.
    var symbol: String?
    var title: String
    var message: String?
    var duration: TimeInterval = 4
    var onClick: (() -> Void)?
    /// What Command-Return does while the toast is showing.
    var action: Action?
    /// Shows the seconds left, for a trusted skill about to run.
    var countsDown = false
    /// Orange, for something risky that's about to happen by itself.
    var isWarning = false
    /// Called when the time runs out without a click, a shortcut or a dismissal.
    var onExpire: (() -> Void)?

    struct Action {
        var label: String
        var handler: () -> Void
    }
}

/// Shows toasts just under the menu bar, newest on top, without taking
/// focus from the app in front.
final class ToastCenter {
    static let shared = ToastCenter()
    static let maxShowing = 3
    private static let gap: CGFloat = 8

    private var showing: [ToastPanel] = []
    private var actionKey: Hotkey?
    private var dismissKey: Hotkey?

    func show(_ toast: Toast) {
        let panel = ToastPanel(toast)
        panel.onDone = { [weak self, weak panel] in
            guard let self, let panel else { return }
            remove(panel)
        }
        showing.insert(panel, at: 0)
        for old in showing.dropFirst(Self.maxShowing) { remove(old) }
        layout(entering: panel)
        panel.arrive()
        updateShortcuts()
    }

    /// Command-Return and Command-Escape belong to Quickly only while a
    /// toast with an action is on screen. The rest of the time other apps
    /// get them as usual.
    private func updateShortcuts() {
        let hasAction = showing.contains { $0.toast.action != nil }
        guard hasAction != (actionKey != nil) else { return }
        if hasAction {
            actionKey = Hotkey(KeyCombo(keyCode: UInt32(kVK_Return), modifiers: UInt32(cmdKey))) { [weak self] _ in self?.performAction() }
            dismissKey = Hotkey(KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: UInt32(cmdKey))) { [weak self] _ in self?.dismissNewest() }
        } else {
            actionKey = nil
            dismissKey = nil
        }
    }

    /// Does what the newest toast with an action offers.
    func performAction() {
        guard let panel = showing.first(where: { $0.toast.action != nil }) else { return }
        let action = panel.toast.action
        remove(panel)
        action?.handler()
    }

    func dismissNewest() {
        if let panel = showing.first { remove(panel) }
    }

    var windowNumbers: [Int] { showing.map(\.windowNumber) }

    private func remove(_ panel: ToastPanel) {
        guard let position = showing.firstIndex(where: { $0 === panel }) else { return }
        showing.remove(at: position)
        panel.leave()
        layout(entering: nil)
        updateShortcuts()
    }

    private func layout(entering: ToastPanel?) {
        guard let screen = NSScreen.main else { return }
        var top = screen.visibleFrame.maxY - 8
        for panel in showing {
            let card = panel.cardSize
            let origin = NSPoint(x: (screen.frame.midX - card.width / 2).rounded() - ToastPanel.margin,
                                 y: top - card.height - ToastPanel.margin)
            if panel === entering {
                panel.setFrameOrigin(origin)
            } else if panel.frame.origin != origin {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.22
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(NSRect(origin: origin, size: panel.frame.size), display: true)
                }
            }
            top -= card.height + Self.gap
        }
    }
}

final class ToastPanel: NSPanel {
    /// Clear space around the card, inside the window, for the shadow.
    static let margin: CGFloat = 36

    let cardSize: NSSize
    var onDone: (() -> Void)?
    let toast: Toast
    private var timer: Timer?
    private var remaining: TimeInterval
    private var timerStarted = Date()
    private var hintLabel: NSTextField?
    private var ticker: Timer?

    private func updateCountdown() {
        guard toast.countsDown, let action = toast.action else { return }
        let running = timer?.isValid == true
        let left = running ? remaining - Date().timeIntervalSince(timerStarted) : remaining
        hintLabel?.stringValue = "⌘↩ " + action.label + "  " + String(max(0, Int(left.rounded(.up))))
    }

    init(_ toast: Toast) {
        self.toast = toast
        remaining = toast.duration

        let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let messageFont = NSFont.systemFont(ofSize: 12, weight: .regular)
        let title = NSTextField(labelWithString: toast.title)
        title.font = titleFont
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        let message = toast.message.map { text -> NSTextField in
            let label = NSTextField(labelWithString: text)
            label.font = messageFont
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            return label
        }
        let icon = toast.symbol.flatMap { name -> NSImageView? in
            let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return nil }
            let view = NSImageView(image: image)
            view.contentTintColor = .secondaryLabelColor
            return view
        }

        let hint = toast.action.map { action -> NSTextField in
            // Measured at its widest, so the card doesn't change size as the seconds tick.
            let label = NSTextField(labelWithString: "⌘↩ " + action.label + (toast.countsDown ? "  00" : ""))
            label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            label.textColor = .secondaryLabelColor
            return label
        }
        let hintSize = hint?.intrinsicContentSize ?? .zero
        let hintWidth: CGFloat = hint == nil ? 0 : ceil(hintSize.width) + 6 + 16

        let maxText: CGFloat = 380
        let titleSize = title.intrinsicContentSize
        let messageSize = message?.intrinsicContentSize ?? .zero
        // A label needs a little more than its text measures, or it truncates.
        let textWidth = min(maxText, ceil(max(titleSize.width, messageSize.width)) + 6)
        let textHeight = ceil(titleSize.height) + (message == nil ? 0 : ceil(messageSize.height) + 1)
        let iconWidth: CGFloat = icon == nil ? 0 : 24 + 8
        let padding = NSSize(width: 18, height: 11)
        cardSize = NSSize(width: max(140, textWidth + iconWidth + hintWidth + padding.width * 2), height: textHeight + padding.height * 2)

        let size = NSSize(width: cardSize.width + Self.margin * 2, height: cardSize.height + Self.margin * 2)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
        isReleasedWhenClosed = false

        let cardFrame = NSRect(x: Self.margin, y: Self.margin, width: cardSize.width, height: cardSize.height)
        let radius = min(cardSize.height / 2, 20)
        let root = ShadowView(frame: NSRect(origin: .zero, size: size))
        root.cornerRadius = radius
        root.shadowOpacity = 0.22
        root.shadowRadius = 16
        root.shadowOffset = CGSize(width: 0, height: -6)
        root.shape = cardFrame
        root.onClickOutside = {}
        let glass = NSGlassEffectView(frame: cardFrame)
        glass.cornerRadius = radius
        glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.45)
        let card = ToastCard(frame: NSRect(origin: .zero, size: cardSize))
        card.cornerRadius = radius
        card.onHover = { [weak self] inside in inside ? self?.pause() : self?.resume() }
        card.onClick = { [weak self] in
            self?.toast.onClick?()
            self?.onDone?()
        }
        glass.contentView = card
        root.addSubview(glass)
        contentView = root

        // Laid out by hand, top down; the card is flipped.
        var x = padding.width
        if let icon {
            icon.frame = NSRect(x: x, y: (cardSize.height - 22) / 2, width: 24, height: 22)
            card.addSubview(icon)
            x += iconWidth
        }
        title.frame = NSRect(x: x, y: padding.height, width: textWidth, height: ceil(titleSize.height))
        card.addSubview(title)
        if let message {
            message.frame = NSRect(x: x, y: title.frame.maxY + 1, width: textWidth, height: ceil(messageSize.height))
            card.addSubview(message)
        }
        if let hint {
            hint.frame = NSRect(x: cardSize.width - padding.width - ceil(hintSize.width) - 4, y: ((cardSize.height - hintSize.height) / 2).rounded(),
                                width: ceil(hintSize.width) + 6, height: ceil(hintSize.height))
            card.addSubview(hint)
            hintLabel = hint
        }
        card.isWarning = toast.isWarning
        updateCountdown()
        setAccessibilityLabel([toast.title, toast.message].compactMap { $0 }.joined(separator: ". "))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Slides down from under the menu bar and fades in.
    func arrive() {
        orderFrontRegardless()
        if let layer = contentView?.layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.14
            layer.add(fade, forKey: "fade")
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let spring = CASpringAnimation(keyPath: "transform.translation.y")
                spring.fromValue = Self.margin - 6
                spring.toValue = 0
                spring.mass = 1
                spring.stiffness = 380
                spring.damping = 30
                spring.duration = spring.settlingDuration
                layer.add(spring, forKey: "arrive")
            }
        }
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: [toast.title, toast.message].compactMap { $0 }.joined(separator: ". "),
            .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
        resume()
    }

    func leave() {
        timer?.invalidate()
        ticker?.invalidate()
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.orderOut(nil) }
        }
    }

    /// Hovering holds the toast on screen.
    private func pause() {
        guard let timer, timer.isValid else { return }
        timer.invalidate()
        ticker?.invalidate()
        remaining = max(1, remaining - Date().timeIntervalSince(timerStarted))
    }

    private func resume() {
        timer?.invalidate()
        timerStarted = Date()
        timer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.toast.onExpire?()
                self?.onDone?()
            }
        }
        if toast.countsDown {
            ticker?.invalidate()
            ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateCountdown() }
            }
        }
    }
}

private final class ToastCard: NSView {
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var cornerRadius: CGFloat = 18
    var isWarning = false

    override var isFlipped: Bool { true }

    /// A wash of the window color under the text. Glass goes dark over a
    /// dark desktop while the text stays the app's color; a toast is small,
    /// sits over anything, and has to read at a glance.
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.withAlphaComponent(0.62).setFill()
        let shape = NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
        shape.fill()
        if isWarning {
            NSColor.systemOrange.withAlphaComponent(0.30).setFill()
            shape.fill()
        }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseUp(with event: NSEvent) { onClick?() }
    // Clicks on the labels count as clicks on the card.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }
}

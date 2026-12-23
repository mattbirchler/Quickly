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
    /// Something finished well: a band of light crosses it as it arrives.
    var isFinish = false
    /// Stays, with a light growing around it, until `ToastCenter.finish`.
    var isWaiting = false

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
    var recordingShortcut = false { didSet { updateShortcuts() } }

    @discardableResult
    func show(_ toast: Toast) -> ToastPanel {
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
        return panel
    }

    /// What a waiting toast was waiting for is here. Its light closes and it goes.
    func finish(_ panel: ToastPanel) {
        guard showing.contains(where: { $0 === panel }) else { return }
        panel.closeLight { [weak self] in self?.remove(panel) }
    }

    /// Command-Return and Command-Escape belong to Quickly only while a
    /// toast with an action is on screen. The rest of the time other apps
    /// get them as usual.
    private func updateShortcuts() {
        let hasAction = !recordingShortcut && showing.contains { $0.toast.action != nil }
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
    private var light: WaitingLight?
    private let cardRadius: CGFloat

    init(_ toast: Toast) {
        self.toast = toast
        remaining = toast.duration

        let titleFont = NSFont.instrument(ofSize: 13, weight: .semibold)
        let messageFont = NSFont.instrument(ofSize: 12, weight: .regular)
        let title = NSTextField(labelWithString: toast.title)
        title.font = titleFont
        title.textColor = QuicklyStyle.text
        title.lineBreakMode = .byTruncatingTail
        let message = toast.message.map { text -> NSTextField in
            let label = NSTextField(labelWithString: text)
            label.font = messageFont
            label.textColor = QuicklyStyle.muted
            label.lineBreakMode = .byTruncatingTail
            return label
        }
        let icon = toast.symbol.flatMap { name -> NSImageView? in
            let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return nil }
            let view = NSImageView(image: image)
            view.contentTintColor = QuicklyStyle.highlight
            return view
        }

        let hint = toast.action.map { action -> NSTextField in
            let label = NSTextField(labelWithString: "⌘↩ " + action.label)
            label.font = NSFont.instrument(ofSize: 12, weight: .medium)
            label.textColor = QuicklyStyle.muted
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
        let padding = NSSize(width: 16, height: 13)
        cardSize = NSSize(width: max(140, textWidth + iconWidth + hintWidth + padding.width * 2), height: textHeight + padding.height * 2)

        cardRadius = min(cardSize.height / 2, 14)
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
        let radius = cardRadius
        let root = ShadowView(frame: NSRect(origin: .zero, size: size))
        root.cornerRadius = radius
        root.shadowOpacity = 0.22
        root.shadowRadius = 16
        root.shadowOffset = CGSize(width: 0, height: -6)
        root.shape = cardFrame
        root.onClickOutside = {}
        let card = ToastCard(frame: cardFrame)
        card.cornerRadius = radius
        card.onHover = { [weak self] inside in inside ? self?.pause() : self?.resume() }
        card.onClick = { [weak self] in
            self?.toast.onClick?()
            self?.onDone?()
        }
        root.addSubview(card)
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
            card.keyFrame = hint.frame.insetBy(dx: -6, dy: -4)
            card.addSubview(hint)
        }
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
        if toast.isFinish || toast.isWaiting {
            // Once it has landed, or the light would be moving two ways at once.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in self?.playLight() }
        }
    }

    private func playLight() {
        guard isVisible, let root = contentView, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let card = NSRect(x: Self.margin, y: Self.margin, width: cardSize.width, height: cardSize.height)
        if toast.isFinish { return FinishLight.play(over: card, in: root, cornerRadius: cardRadius) }
        guard !isClosing else { return }
        let light = WaitingLight(frame: card, cornerRadius: cardRadius)
        root.addSubview(light)
        light.start()
        self.light = light
    }

    private var isClosing = false

    func closeLight(completion: @escaping () -> Void) {
        guard !isClosing else { return }
        isClosing = true
        if let light { light.close(completion: completion) } else { completion() }
    }

    func leave() {
        timer?.invalidate()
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
        remaining = max(1, remaining - Date().timeIntervalSince(timerStarted))
    }

    private func resume() {
        timer?.invalidate()
        guard !toast.isWaiting else { return }
        timerStarted = Date()
        timer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onDone?()
            }
        }
    }
}

private final class ToastCard: NSView {
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var cornerRadius: CGFloat = 18

    override var isFlipped: Bool { true }

    var keyFrame = NSRect.zero
    override func draw(_ dirtyRect: NSRect) {
        QuicklyStyle.surface.setFill()
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius, yRadius: cornerRadius)
        shape.fill()
        shape.lineWidth = 1
        QuicklyStyle.highlight.withAlphaComponent(0.14).setStroke()
        shape.stroke()
        if !keyFrame.isEmpty {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: keyFrame, xRadius: 6, yRadius: 6).fill()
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

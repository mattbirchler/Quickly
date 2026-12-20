import SwiftUI

/// A button that shows a shortcut and, once clicked, takes the next key
/// combination pressed as the new one.
struct ShortcutRecorder: NSViewRepresentable {
    let combo: KeyCombo?
    let onChange: (KeyCombo) -> Void

    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.update(combo: combo, onChange: onChange)
        return button
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RecorderButton, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }

    func updateNSView(_ button: RecorderButton, context: Context) {
        button.update(combo: combo, onChange: onChange)
    }
}

final class RecorderButton: NSButton {
    private var combo: KeyCombo?
    private var shortcutTitle: String { combo?.display ?? "Record shortcut" }
    private static weak var active: RecorderButton?
    private var onChange: (KeyCombo) -> Void = { _ in }
    private var monitor: Any?

    func update(combo: KeyCombo?, onChange: @escaping (KeyCombo) -> Void) {
        self.combo = combo
        self.onChange = onChange
        isBordered = false
        font = .systemFont(ofSize: 13, weight: .medium)
        toolTip = "Click to record a shortcut"
        target = self
        action = #selector(toggleRecording)
        if monitor == nil { title = shortcutTitle }
        setAccessibilityLabel(combo.map { "Record shortcut, currently " + $0.display } ?? "Record shortcut")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(combo == nil ? 125 : 110, super.intrinsicContentSize.width + 22), height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        NSColor.labelColor.withAlphaComponent(monitor == nil ? 0.06 : 0.15).setFill()
        path.fill()
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        path.stroke()
        super.draw(dirtyRect)
    }

    @objc private func toggleRecording() {
        if monitor != nil { return stop() }
        Self.active?.stop()
        Self.active = self
        title = "Press keys…"
        SkillShortcuts.shared.suspend()
        NotificationCenter.default.addObserver(self, selector: #selector(cancelRecording),
                                              name: NSWindow.didResignKeyNotification, object: window)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53, flags.isEmpty {
                stop()
            } else if !flags.subtracting(.shift).isEmpty {
                // A shortcut needs Command, Option or Control, or it would
                // swallow ordinary typing everywhere.
                let new = KeyCombo(keyCode: event.keyCode, flags: flags)
                stop(with: new)
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    @objc private func cancelRecording() { stop() }

    private func stop(with new: KeyCombo? = nil) {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        Self.active = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        title = shortcutTitle
        if let new { onChange(new) }
        SkillShortcuts.shared.resume()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, monitor != nil { stop() }
    }
}

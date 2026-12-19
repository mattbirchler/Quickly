import AppKit

/// Speech for the launcher's self-drawn views. The search field keeps the
/// keyboard while the arrow keys move through rows that aren't views, so
/// VoiceOver has to be told what the selection moved to.
enum Spoken {
    /// Set by a debug command: speak (and log) without VoiceOver running.
    static var isTesting = false
    static var log: ((String) -> Void)?
    private static var pending: DispatchWorkItem?
    private static var last = ""

    static var isOn: Bool { isTesting || NSWorkspace.shared.isVoiceOverEnabled }

    /// Says `text`. With `afterTyping`, it waits for a pause first, so a
    /// list that changes on every keystroke doesn't talk over the typing,
    /// and stays quiet if the top result is the one already spoken.
    static func say(_ text: String, in view: NSView, afterTyping: Bool = false) {
        guard isOn, !text.isEmpty else { return }
        pending?.cancel()
        guard afterTyping else { return post(text, in: view) }
        guard text != last else { return }
        let work = DispatchWorkItem { [weak view] in
            if let view { post(text, in: view) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Nothing is showing any more, so the next result is news again.
    static func forget() {
        pending?.cancel()
        last = ""
    }

    private static func post(_ text: String, in view: NSView) {
        last = text
        log?("spoken: \(text)")
        guard let window = view.window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

/// One drawn thing (a result row, an emoji) as VoiceOver, Voice Control
/// and Switch Control see it: a name, a place on screen, and a press.
/// AppKit asks about it on the main thread.
nonisolated final class DrawnElement: NSAccessibilityElement, @unchecked Sendable {
    private let frame: @MainActor () -> NSRect
    private let selected: @MainActor () -> Bool
    private let press: @MainActor () -> Void

    @MainActor
    init(in parent: NSView, label: String, help: String? = nil, frame: @escaping @MainActor () -> NSRect,
         selected: @escaping @MainActor () -> Bool, press: @escaping @MainActor () -> Void) {
        self.frame = frame
        self.selected = selected
        self.press = press
        super.init()
        setAccessibilityParent(parent)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        if let help { setAccessibilityHelp(help) }
    }

    override func accessibilityFrame() -> NSRect {
        let frame = frame
        return MainActor.assumeIsolated { frame() }
    }

    override func isAccessibilitySelected() -> Bool {
        let selected = selected
        return MainActor.assumeIsolated { selected() }
    }

    override func accessibilityPerformPress() -> Bool {
        let press = press
        MainActor.assumeIsolated { press() }
        return true
    }
}

extension NSView {
    /// A rectangle of this view, in the screen coordinates accessibility uses.
    func screenRect(_ rect: NSRect) -> NSRect {
        window?.convertToScreen(convert(rect, to: nil)) ?? .zero
    }
}

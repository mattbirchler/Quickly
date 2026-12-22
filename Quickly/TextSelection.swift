import AppKit
import ApplicationServices
import QuicklyKit

/// The text selected in the app in front, read through Accessibility.
/// Nothing is copied to get it, so the clipboard is never touched.
struct TextSelection {
    static let key = "editSelectedText"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    let text: String
    /// False on a web page or anywhere else that can be read but not typed in.
    let isEditable: Bool
    let app: NSRunningApplication

    private static let queue = DispatchQueue(label: "me.birchtree.Quickly.selection", qos: .userInteractive)

    /// The app to ask. A development build can be pointed at a test app that isn't in front.
    static var source: NSRunningApplication? {
        let arguments = CommandLine.arguments
        if UsageStore.isDevelopment, let flag = arguments.firstIndex(of: "--selection-from"), arguments.indices.contains(flag + 1),
           let pid = Int32(arguments[flag + 1]) { return NSRunningApplication(processIdentifier: pid) }
        return NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
    }

    /// Calls back on the main thread, with nil when there's no selection to work with.
    static func read(from app: NSRunningApplication, then done: @escaping @MainActor (TextSelection?) -> Void) {
        guard AXIsProcessTrusted() else { return done(nil) }
        let pid = app.processIdentifier
        queue.async {
            let found = read(pid)
            DispatchQueue.main.async { done(found.map { TextSelection(text: $0.text, isEditable: $0.isEditable, app: app) }) }
        }
    }

    private nonisolated static func read(_ pid: pid_t) -> (text: String, isEditable: Bool)? {
        let target = AXUIElementCreateApplication(pid)
        // A busy app gets a moment, then it's treated as having nothing selected.
        AXUIElementSetMessagingTimeout(target, 0.4)
        guard let focus = value(target, kAXFocusedUIElementAttribute), CFGetTypeID(focus) == AXUIElementGetTypeID() else { return nil }
        let element = focus as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.4)
        guard value(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              let text = value(element, kAXSelectedTextAttribute) as? String, text.contains(where: { !$0.isWhitespace }) else { return nil }
        var settable: DarwinBoolean = false
        let role = value(element, kAXRoleAttribute) as? String ?? ""
        let isEditable = [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role)
            && AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
        return (text, isEditable)
    }

    private nonisolated static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    /// Whether the same text is still selected in the same app.
    func check(_ done: @escaping @MainActor (Bool) -> Void) {
        guard Self.source?.processIdentifier == app.processIdentifier else { return done(false) }
        Self.read(from: app) { done($0?.text == text) }
    }

    private var line: String { text.split(whereSeparator: \.isWhitespace).prefix(60).joined(separator: " ") }
    /// A few words of it, to say which text is meant.
    var preview: String { line.shortened(to: 34) }
    var searchText: String { String(line.prefix(300)) }
}

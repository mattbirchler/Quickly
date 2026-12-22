import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts text into whatever app is in front: onto the clipboard, a
/// Command-V, then the clipboard goes back to what it held.
///
/// Sending the key press needs macOS's permission to post events, which
/// allowing Quickly under Accessibility also grants. Without it the text
/// stays on the clipboard for a paste by hand.
enum Paster {
    private static let askedKey = "askedForAccessibility"

    static var isAllowed: Bool { CGPreflightPostEventAccess() || AXIsProcessTrusted() }

    /// Shows the system's request for Accessibility permission, the first
    /// time only.
    static func askOnce() {
        guard !isAllowed, !UserDefaults.standard.bool(forKey: askedKey) else { return }
        UserDefaults.standard.set(true, forKey: askedKey)
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Call after the launcher's panel is off screen, so the app in front
    /// has its keyboard focus back.
    ///
    /// - Parameter evenIfNotAllowed: for testing the clipboard half without
    ///   the permission; the key press then goes nowhere.
    /// - Returns: true when the text was pasted, false when it was only copied.
    @discardableResult
    static func paste(_ text: String, evenIfNotAllowed: Bool = false) -> Bool {
        let board = NSPasteboard.general
        guard isAllowed || evenIfNotAllowed else {
            board.clearContents()
            board.setString(text, forType: .string)
            return false
        }
        let saved = contents(of: board)
        board.clearContents()
        board.setString(text, forType: .string)
        // Clipboard managers leave entries with this type out of their history.
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let ours = board.changeCount
        // A moment for the app in front to become key again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            pressCommandV()
            // Then long enough for it to read the clipboard. If something
            // else was copied in the meantime, leave that alone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard board.changeCount == ours else { return }
                board.clearContents()
                if !saved.isEmpty { board.writeObjects(saved) }
                // That was already copied once. It isn't news to the history.
                ClipboardStore.shared.ignoreChange()
            }
        }
        return true
    }

    /// Pastes what's already on the clipboard and leaves it there.
    /// - Returns: false when Quickly isn't allowed to, so it was only copied.
    static func pasteClipboard() -> Bool {
        guard isAllowed, !ClipboardStore.shared.isTesting else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { pressCommandV() }
        return true
    }

    private static func contents(of board: NSPasteboard) -> [NSPasteboardItem] {
        (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let key = keyCode(typing: "v") ?? CGKeyCode(kVK_ANSI_V)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand
            event?.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    /// The key that types this letter on the current keyboard layout. On
    /// Dvorak, V isn't where it is on QWERTY.
    private static func keyCode(typing letter: String) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for code in 0..<UInt16(50) {
                var deadKeys: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
                if status == noErr, length == 1, String(utf16CodeUnits: chars, count: 1) == letter { return CGKeyCode(code) }
            }
            return nil
        }
    }
}

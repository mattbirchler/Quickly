import AppKit
import ApplicationServices
import QuicklyKit

/// Where the next thing typed in another app will go on screen, read
/// through Accessibility.
enum InsertionPoint {
    private static let queue = DispatchQueue(label: "me.birchtree.Quickly.insertion", qos: .userInteractive)

    /// Calls back on the main thread, always after this returns, with the
    /// caret in screen coordinates. Nil when the app doesn't say where it is.
    static func find(in app: NSRunningApplication, then done: @escaping @MainActor (NSRect?) -> Void) {
        // Accessibility measures down from the top of the main display.
        guard AXIsProcessTrusted(), let top = NSScreen.screens.first?.frame.maxY else {
            return DispatchQueue.main.async { done(nil) }
        }
        let pid = app.processIdentifier
        queue.async {
            let found = find(pid).map { NSRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height) }
            DispatchQueue.main.async { done(found) }
        }
    }

    private nonisolated static func find(_ pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        // This is for an animation that follows a pick at once. A slow answer is no use.
        AXUIElementSetMessagingTimeout(app, 0.1)
        guard let field = element(app, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(field, 0.1)
        let fieldFrame = frame(of: field)
        let windowFrame = element(field, kAXWindowAttribute).flatMap(frame(of:))
        func caret(_ rect: CGRect?) -> CGRect? {
            rect.flatMap { EmojiFlight.isCaret($0, in: fieldFrame, window: windowFrame) ? $0 : nil }
        }

        if let raw = value(field, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() {
            var selected = CFRange()
            if AXValueGetValue(raw as! AXValue, .cfRange, &selected), selected.location >= 0 {
                // A paste replaces the selection, so it goes where that starts.
                let start = selected.location
                let before = CFRange(location: start - 1, length: 1)
                let startsLine = start > 0 && isLineBreak(before, in: field)
                if var found = caret(bounds(of: CFRange(location: start, length: 0), in: field)) {
                    // On an empty last line, AppKit answers with the line above.
                    if startsLine, let lineAbove = bounds(of: before, in: field), lineAbove.height < found.height * 1.5,
                       lineAbove.minY...lineAbove.maxY ~= found.midY { found.origin.y += found.height }
                    return found
                }
                // Some apps only measure text that's there: the letter before, or the one after.
                if start > 0, !startsLine,
                   let letter = bounds(of: before, in: field), letter.width > 0,
                   let found = caret(CGRect(x: letter.maxX, y: letter.minY, width: 0, height: letter.height)) { return found }
                let after = CFRange(location: start, length: 1)
                if !isLineBreak(after, in: field), let letter = bounds(of: after, in: field), letter.width > 0,
                   let found = caret(CGRect(x: letter.minX, y: letter.minY, width: 0, height: letter.height)) { return found }
            }
        }
        // Web pages that lay out their own editor answer in text markers instead.
        if let markers = value(field, "AXSelectedTextMarkerRange"),
           let found = caret(rect(field, "AXBoundsForTextMarkerRange", markers)) { return found }
        // Nothing typed yet, so there's nothing to measure. It'll go at the start of the field.
        if let fieldFrame, (value(field, kAXNumberOfCharactersAttribute) as? Int) == 0 {
            let line = min(fieldFrame.height, 20)
            let isOneLine = fieldFrame.height < 50
            return caret(CGRect(x: fieldFrame.minX + 4, y: isOneLine ? fieldFrame.midY - line / 2 : fieldFrame.minY + 4, width: 0, height: line))
        }
        return nil
    }

    private nonisolated static func bounds(of range: CFRange, in field: AXUIElement) -> CGRect? {
        var range = range
        return AXValueCreate(.cfRange, &range).flatMap { rect(field, kAXBoundsForRangeParameterizedAttribute, $0) }
    }

    /// Also true when there's no such letter.
    private nonisolated static func isLineBreak(_ range: CFRange, in field: AXUIElement) -> Bool {
        var range = range, found: CFTypeRef?
        guard let place = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString, place, &found) == .success,
              let letter = found as? String, !letter.isEmpty else { return true }
        return letter.contains(where: \.isNewline)
    }

    private nonisolated static func rect(_ field: AXUIElement, _ attribute: String, _ parameter: CFTypeRef) -> CGRect? {
        var found: CFTypeRef?, rect = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(field, attribute as CFString, parameter, &found) == .success,
              let found, CFGetTypeID(found) == AXValueGetTypeID(), AXValueGetValue(found as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }

    private nonisolated static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = value(element, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private nonisolated static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let found = value(parent, attribute), CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        return (found as! AXUIElement)
    }

    private nonisolated static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }
}

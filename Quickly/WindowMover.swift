import AppKit
import ApplicationServices
import QuicklyKit

/// Moves the front app's window through Accessibility, the same permission
/// pasting uses. Call it once the launcher is off screen.
enum WindowMover {
    enum Problem: Error {
        case notAllowed, noWindow, fullScreen, oneDisplay, refused, nothingToRestore
        var text: String {
            switch self {
            case .notAllowed: "Allow Quickly to move windows"
            case .noWindow: "There’s no window to move"
            case .fullScreen: "This window is in full screen"
            case .oneDisplay: "There’s only one display"
            case .refused: "This window can’t do that"
            case .nothingToRestore: "Quickly hasn’t moved this window"
            }
        }
    }

    static func perform(_ move: WindowMove) throws(Problem) {
        guard AXIsProcessTrusted() else { throw .notAllowed }
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() else { throw .noWindow }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        // A stuck app must not take Quickly with it.
        AXUIElementSetMessagingTimeout(app, 0.6)
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute) else { throw .noWindow }
        AXUIElementSetMessagingTimeout(window, 0.6)
        let isFullScreen = (value(window, "AXFullScreen") as? Bool) == true
        if move == .fullScreen {
            guard AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, isFullScreen ? kCFBooleanFalse : kCFBooleanTrue) == .success else { throw .refused }
            return
        }
        if move == .minimize {
            guard AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success else { throw .refused }
            return
        }
        if isFullScreen { throw .fullScreen }
        guard let current = frame(of: window) else { throw .noWindow }
        if move == .restore {
            guard let index = moved.firstIndex(where: { CFEqual($0.window, window) }) else { throw .nothingToRestore }
            let original = moved.remove(at: index).original
            setSize(original.size, of: window)
            guard setOrigin(original.origin, of: window) else { throw .refused }
            setSize(original.size, of: window)
            return
        }
        let screens = usableScreens()
        if move == .nextDisplay || move == .previousDisplay, screens.count < 2 { throw .oneDisplay }
        guard let target = move.frame(for: current, screens: screens) else { throw .noWindow }

        // Some apps animate every change while this is on, and land in the wrong place.
        let enhanced = "AXEnhancedUserInterface" as CFString
        let wasEnhanced = (value(app, enhanced as String) as? Bool) == true
        if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanFalse) }
        defer { if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanTrue) } }

        // A window can be held to the size of the display it's on, so set the size again after it moves.
        setSize(target.size, of: window)
        guard setOrigin(target.origin, of: window) else { throw .refused }
        setSize(target.size, of: window)
        remember(window, was: current)
    }

    /// Windows Quickly has moved, with where each one was before its first move, and where Quickly left it.
    /// In memory only, and only the last 40.
    private static var moved: [(window: AXUIElement, original: CGRect, left: CGRect)] = []

    private static func remember(_ window: AXUIElement, was frame: CGRect) {
        let now = self.frame(of: window) ?? frame
        if let index = moved.firstIndex(where: { CFEqual($0.window, window) }) {
            // Still where Quickly put it: the place to go back to is the one from before. Moved by hand since: that's the new one.
            let known = moved.remove(at: index)
            let untouched = abs(known.left.minX - frame.minX) < 2 && abs(known.left.minY - frame.minY) < 2
                && abs(known.left.width - frame.width) < 2 && abs(known.left.height - frame.height) < 2
            moved.append((window, untouched ? known.original : frame, now))
        } else {
            moved.append((window, frame, now))
        }
        if moved.count > 40 { moved.removeFirst(moved.count - 40) }
    }

    /// Each display without its menu bar and Dock, left to right, with y going down from the top of the main one.
    private static func usableScreens() -> [CGRect] {
        guard let top = NSScreen.screens.first?.frame.maxY else { return [] }
        return NSScreen.screens.map(\.visibleFrame)
            .map { CGRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height) }
            .sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var found: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success ? found : nil
    }

    private static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        guard let found = value(parent, name), CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        return (found as! AXUIElement)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = value(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = value(window, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    @discardableResult
    private static func setSize(_ size: CGSize, of window: AXUIElement) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) == .success
    }

    private static func setOrigin(_ origin: CGPoint, of window: AXUIElement) -> Bool {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }
}

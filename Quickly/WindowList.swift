import AppKit
import ApplicationServices
import QuicklyKit

/// The open windows of every app, read through Accessibility.
///
/// Each app is a question that can go unanswered, so this reads in the
/// background, gives an app a short time to reply, and hands over what it
/// has as each app comes in. Read once per trip to the launcher.
final class WindowList {
    private(set) var windows: [OpenWindow] = []
    /// Called on the main thread as apps answer.
    var onRead: (() -> Void)?
    private(set) var isDone = false

    private var handles: [Int: (window: AXUIElement, pid: pid_t, icon: String?)] = [:]
    private var isReading = false
    private var generation = 0
    private nonisolated static let queue = DispatchQueue(label: "me.birchtree.Quickly.windows", qos: .userInitiated)

    func reset() {
        generation += 1
        isReading = false
        isDone = false
        windows = []
        handles = [:]
    }

    func iconPath(for id: Int) -> String? { handles[id]?.icon }

    func prepare() {
        guard !isReading, AXIsProcessTrusted() else { return }
        isReading = true
        let generation = generation
        // The app the launcher opened over comes first: its other windows are the likeliest to be wanted.
        let front = TextSelection.source?.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0 != .current }
            .sorted { ($0.processIdentifier == front ? 0 : 1) < ($1.processIdentifier == front ? 0 : 1) }
            .map { (pid: $0.processIdentifier, name: $0.localizedName ?? "App", icon: $0.bundleURL?.path) }
        // An app outside the Applications folders has no picture ready yet.
        IconCache.shared.warm(apps.compactMap(\.icon).filter { IconCache.shared.image(for: $0) == nil })
        Self.queue.async {
            var next = 0
            for app in apps {
                let found = Self.read(app.pid)
                guard !found.isEmpty else { continue }
                let first = next
                next += found.count
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == generation else { return }
                    for (offset, item) in found.enumerated() {
                        // An untitled window goes by its app's name.
                        windows.append(OpenWindow(id: first + offset, app: app.name, title: item.title.isEmpty ? app.name : item.title,
                                                  isMinimized: item.minimized))
                        handles[first + offset] = (item.window, app.pid, app.icon)
                    }
                    onRead?()
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == generation else { return }
                isDone = true
                onRead?()
            }
        }
    }

    private nonisolated static func read(_ pid: pid_t) -> [(window: AXUIElement, title: String, minimized: Bool)] {
        let app = AXUIElementCreateApplication(pid)
        // An app that's beachballing shouldn't hold up the rest.
        AXUIElementSetMessagingTimeout(app, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement] else { return [] }
        func text(_ element: AXUIElement, _ attribute: String) -> String {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            return (value as? String) ?? ""
        }
        var found: [(AXUIElement, String, Bool)] = []
        for window in list.prefix(40) {
            // Palettes, popovers and sheets aren't places to go.
            let subrole = text(window, kAXSubroleAttribute)
            guard subrole == (kAXStandardWindowSubrole as String) || subrole == (kAXDialogSubrole as String) else { continue }
            var minimized: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
            let title = String(text(window, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            found.append((window, title, (minimized as? Bool) ?? false))
        }
        return found
    }

    /// Brings the window forward, out of the Dock if it's there.
    /// - Returns: false when the window is gone.
    @discardableResult
    func show(_ id: Int) -> Bool {
        guard let handle = handles[id], let app = NSRunningApplication(processIdentifier: handle.pid) else { return false }
        AXUIElementSetAttributeValue(handle.window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        let raised = AXUIElementPerformAction(handle.window, kAXRaiseAction as CFString) == .success
        AXUIElementSetAttributeValue(handle.window, kAXMainAttribute as CFString, kCFBooleanTrue)
        app.activate()
        return raised
    }
}

import AppKit
import ApplicationServices
import QuicklyKit

/// The menu commands of the app in front, read through Accessibility.
///
/// Every item is a question to the other app, so this waits until something
/// is typed, asks in the background, and hands over each menu as it's read.
/// What it found is kept for the next time the launcher opens over that app.
final class MenuReader {
    private(set) var commands: [MenuCommand] = []
    private(set) var app: NSRunningApplication?
    /// Called on the main thread with the commands of each menu as it's read.
    var onRead: (() -> Void)?

    private var known: [pid_t: [MenuCommand]] = [:]
    private var isReading = false
    /// True once this trip's read has finished.
    private(set) var isDone = false
    private var generation = 0
    private nonisolated static let queue = DispatchQueue(label: "me.birchtree.Quickly.menus", qos: .userInitiated)

    /// A new trip to the launcher: whatever was in front may have changed.
    func reset() {
        generation += 1
        isReading = false
        isDone = false
        commands = []
        app = nil
    }

    /// Reads the front app's menus, once per trip.
    func prepare() {
        guard !isReading, AXIsProcessTrusted(), let front = TextSelection.source else { return }
        isReading = true
        app = front
        let pid = front.processIdentifier, generation = generation
        // Last time's commands do until the new ones are in.
        let old = known[pid] ?? []
        commands = old
        Self.queue.async {
            let started = CACurrentMediaTime()
            var found: [MenuCommand] = [], sent = 0.0
            let isWhole = Self.read(pid) { menu in
                found += menu
                // Often enough to look alive in a slow app, without redrawing for each menu of a quick one.
                guard CACurrentMediaTime() - sent > 0.15 else { return }
                sent = CACurrentMediaTime()
                let soFar = found
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == generation, old.isEmpty else { return }
                    commands = soFar
                    onRead?()
                }
            }
            let all = found
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                known = known.filter { NSRunningApplication(processIdentifier: $0.key) != nil }
                // A read that was cut short doesn't replace one that got further.
                let all = isWhole || all.count >= old.count ? all : old
                known[pid] = all
                DebugCommands.logIfInstalled(String(format: "menus: %d commands from %@ in %.0f ms", all.count, front.localizedName ?? "?",
                                                    (CACurrentMediaTime() - started) * 1000))
                guard self.generation == generation else { return }
                isDone = true
                guard all != commands || all.isEmpty else { return }
                commands = all
                onRead?()
            }
        }
    }

    // MARK: Reading

    private nonisolated static let limit = 4000, seconds = 3.0

    /// Only commands that can be used right now. An app that takes too long is
    /// left with what it gave, and this returns false.
    @discardableResult
    private nonisolated static func read(_ pid: pid_t, each: ([MenuCommand]) -> Void) -> Bool {
        let deadline = CACurrentMediaTime() + seconds
        var count = 0
        func walk(_ element: AXUIElement, path: [String], place: [Int], into found: inout [MenuCommand]) {
            for (index, item) in items(of: element).enumerated() {
                guard count < limit, CACurrentMediaTime() < deadline else { return }
                guard !item.title.isEmpty, item.isEnabled else { continue }
                let place = place + [index]
                if let submenu = item.submenu {
                    // Every app has the same Services, and there can be hundreds.
                    if path.count < 4, !(path.count == 1 && item.title == "Services") { walk(submenu, path: path + [item.title], place: place, into: &found) }
                } else {
                    count += 1
                    found.append(MenuCommand(title: item.title, path: path, shortcut: item.shortcut, place: place))
                }
            }
        }
        guard let bar = menuBar(pid) else { return false }
        for (index, menu) in items(of: bar).enumerated() where index > 0 {
            // The first is the Apple menu, the same everywhere.
            guard let submenu = menu.submenu, menu.isEnabled, CACurrentMediaTime() < deadline else { continue }
            var found: [MenuCommand] = []
            walk(submenu, path: [menu.title], place: [index], into: &found)
            if !found.isEmpty { each(found) }
        }
        return count > 0 && count < limit && CACurrentMediaTime() < deadline
    }

    private nonisolated static func menuBar(_ pid: pid_t) -> AXUIElement? {
        let target = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(target, 0.5)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, kAXMenuBarAttribute as CFString, &bar) == .success, let bar,
              CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        return (bar as! AXUIElement)
    }

    private nonisolated struct Item {
        let element: AXUIElement
        let title: String
        let isEnabled: Bool
        let shortcut: String?
        let submenu: AXUIElement?
    }

    private nonisolated static var attributes: CFArray {
        [kAXTitleAttribute, kAXEnabledAttribute, kAXChildrenAttribute, kAXMenuItemCmdCharAttribute,
         kAXMenuItemCmdGlyphAttribute, kAXMenuItemCmdModifiersAttribute] as CFArray
    }

    private nonisolated static func items(of menu: AXUIElement) -> [Item] {
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menu, kAXChildrenAttribute as CFString, &children) == .success,
              let children = children as? [AXUIElement] else { return [] }
        let attributes = attributes
        return children.map { child in
            // One question for all of it, not six.
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(child, attributes, [], &values) == .success, let values = values as? [Any], values.count == 6 else {
                return Item(element: child, title: "", isEnabled: false, shortcut: nil, submenu: nil)
            }
            let submenu = (values[2] as? [AXUIElement])?.first
            let shortcut = submenu != nil ? nil : MenuCommand.shortcut(character: values[3] as? String, glyph: values[4] as? Int, modifiers: values[5] as? Int ?? 0)
            return Item(element: child, title: values[0] as? String ?? "", isEnabled: values[1] as? Bool ?? false, shortcut: shortcut, submenu: submenu)
        }
    }

    // MARK: Running

    enum Outcome { case ran, gone, disabled }

    /// Finds the command again by where it was, checks it's still the same
    /// one, and presses it. Menus change, and the wrong command could do harm.
    static func run(_ command: MenuCommand, in app: NSRunningApplication, then done: @escaping @MainActor (Outcome) -> Void) {
        let pid = app.processIdentifier
        // A moment for the app to have the keyboard back, the same as a paste.
        queue.asyncAfter(deadline: .now() + 0.06) {
            let outcome = press(command, pid)
            DispatchQueue.main.async { done(outcome) }
        }
    }

    private nonisolated static func press(_ command: MenuCommand, _ pid: pid_t) -> Outcome {
        guard var menu = menuBar(pid), let last = command.place.last else { return .gone }
        for (depth, index) in command.place.dropLast().enumerated() {
            let all = items(of: menu), title = command.path[depth]
            guard let next = all.indices.contains(index) && all[index].title == title ? all[index] : all.first(where: { $0.title == title }),
                  let submenu = next.submenu else { return .gone }
            menu = submenu
        }
        let all = items(of: menu)
        guard let item = all.indices.contains(last) && all[last].title == command.title ? all[last] : all.first(where: { $0.title == command.title && $0.submenu == nil })
        else { return .gone }
        guard item.isEnabled else { return .disabled }
        // A command that opens a dialog doesn't answer until it closes. That
        // comes back as a timeout, and it has run, so it's never tried again.
        AXUIElementSetMessagingTimeout(item.element, 1)
        let result = AXUIElementPerformAction(item.element, kAXPressAction as CFString)
        return result == .invalidUIElement || result == .actionUnsupported ? .gone : .ran
    }

    #if DEBUG
    /// How many commands each open app has and how long they take to read. Names no commands.
    static func measure() {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { ($0.processIdentifier, $0.localizedName ?? "?") }
        queue.async {
            for (pid, name) in apps {
                let started = CACurrentMediaTime()
                var count = 0, first = 0.0
                read(pid) { if count == 0 { first = CACurrentMediaTime() - started }; count += $0.count }
                let line = String(format: "measure: %@ %d commands, first menu %.0f ms, all %.0f ms", name, count, first * 1000, (CACurrentMediaTime() - started) * 1000)
                DispatchQueue.main.async { DebugCommands.log(line) }
            }
            DispatchQueue.main.async { DebugCommands.log("measure: done") }
        }
    }
    #endif
}

import AppKit
import Observation
import QuicklyKit
import SwiftUI

/// Capture the selected item when opening. A late file-search reply must
/// never redirect an action to a different result at the same row index.
struct ActionList {
    struct Item {
        let title: String
        let symbol: String
        let detail: String
        let shortcutID: String?
        var aliasID: String?
        let perform: () -> Void
    }

    let title: String
    var items: [Item] = []

    mutating func add(_ title: String, _ symbol: String, _ detail: String = "", perform: @escaping () -> Void) {
        items.append(Item(title: title, symbol: symbol, detail: detail, shortcutID: nil, perform: perform))
    }

    mutating func shortcut(_ id: String) {
        let shortcuts = ItemShortcuts.shared
        let combo = shortcuts.assignments[id]
        let detail = shortcuts.unavailable.contains(id) ? "Unavailable" : combo?.display ?? ""
        items.append(Item(title: combo == nil ? "Set Keyboard Shortcut" : "Change Keyboard Shortcut",
                          symbol: "keyboard", detail: detail, shortcutID: id, perform: {}))
        if combo != nil {
            add("Remove Keyboard Shortcut", "delete.left") {
                if !shortcuts.clear(id) { ActionList.notify("Couldn’t remove shortcut") }
            }
        }
    }

    /// A short keyword typed in the launcher: "v" for the volume skill.
    mutating func alias(_ target: String) {
        let current = AliasStore.shared.aliases.alias(for: target)
        items.append(Item(title: current == nil ? "Set Alias" : "Change Alias", symbol: "character.cursor.ibeam",
                          detail: current ?? "", shortcutID: nil, aliasID: target, perform: {}))
        if current != nil {
            add("Remove Alias", "delete.left") {
                AliasStore.shared.remove(target)
                ActionList.notify("Alias removed")
            }
        }
    }

    mutating func pin(_ key: String, active: Bool) {
        let home = HomeStore.shared
        let pinned = (active ? home.activeLayout : home.layout).pins.contains(key)
        add(pinned ? "Unpin from Home" : "Pin to Home", pinned ? "pin.slash" : "pin", active ? "⌘P" : "") {
            if !pinned { home.hidden.remove(key) }
            if active { home.activeLayout.togglePin(key) } else { home.layout.togglePin(key) }
            Self.notify(pinned ? "Unpinned from Home" : "Pinned to Home")
        }
    }

    static func notify(_ title: String) {
        ToastCenter.shared.show(Toast(title: title, duration: 2))
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Keep the original window key while the menu is open. Its field editor
/// retains the query, selection, undo stack and nonactivating-panel focus.
@Observable
final class ActionMenu: NSObject {
    static let shared = ActionMenu()
    private weak var owner: NSWindow?
    private var panel: NSPanel?
    private var list = ActionList(title: "")
    private var monitor: Any?
    private(set) var filter = "" { didSet { fitMenu() } }
    private(set) var selection = 0
    private(set) var recording: String? { didSet { fitMenu() } }
    private(set) var error: String?
    /// The target an alias is being typed for.
    private(set) var naming: String? { didSet { fitMenu() } }
    private(set) var aliasText = ""
    var title: String { list.title }
    var matches: [ActionList.Item] { list.items.filter { ActionFilter.matches($0.title, query: filter) } }

    func install(open: @escaping (NSWindow) -> Void) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type != .keyDown {
                if let panel, event.window !== panel { dismiss() }
                return event
            }
            if recording != nil { record(event); return nil }
            if naming != nil { name(event); return nil }
            guard !ItemShortcuts.shared.recording else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
                if !event.isARepeat, let window = NSApp.keyWindow {
                    if panel != nil { dismiss() } else { open(window) }
                }
                return nil
            }
            guard panel != nil else { return event }
            if flags.contains(.command) && event.keyCode != 51 {
                dismiss()
                return event
            }
            switch event.keyCode {
            case 53: dismiss()
            case 36, 76: if !event.isARepeat { choose(selection) }
            case 125, 126, 48:
                let count = matches.count
                if count > 0 {
                    let back = event.keyCode == 126 || (event.keyCode == 48 && flags.contains(.shift))
                    selection = (selection + count + (back ? -1 : 1)) % count
                    if let view = panel?.contentView { Spoken.say(matches[selection].title, in: view) }
                }
            case 51:
                if flags.contains(.command) { filter = "" } else if !filter.isEmpty { filter.removeLast() }
                selection = 0
            default:
                if let text = event.characters, !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil,
                   !text.unicodeScalars.contains(where: { (0xf700...0xf8ff).contains($0.value) }) {
                    filter += text
                    selection = 0
                }
            }
            return nil
        }
    }

    private var menuHeight: CGFloat {
        recording != nil || naming != nil ? 242 : CGFloat(max(1, min(8, matches.count))) * 37 + 98
    }

    private func fitMenu() {
        guard let panel, let screen = panel.screen?.visibleFrame else { return }
        let old = panel.frame
        let height = min(menuHeight, screen.height - 32)
        guard height != old.height else { return }
        let y = max(screen.minY + 10, old.maxY - height)
        panel.setFrame(NSRect(x: old.minX, y: y, width: old.width, height: height), display: true)
    }

    func show(_ actions: ActionList, in window: NSWindow, anchor: NSPoint? = nil) {
        if panel != nil { dismiss(); return }
        guard !actions.items.isEmpty, !ItemShortcuts.shared.recording else { return }
        Usage.record(.actionMenuOpened)
        list = actions
        filter = ""
        selection = 0
        owner = window
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        let width = min(358, screen.width - 32)
        let height = min(menuHeight, screen.height - 32)
        let x = anchor.map { $0.x - width } ?? window.frame.midX - width / 2
        let y = anchor.map { $0.y - height } ?? window.frame.midY - height / 2
        let frame = NSRect(x: max(screen.minX + 10, min(x, screen.maxX - width - 10)).rounded(),
                           y: max(screen.minY + 10, min(y, screen.maxY - height - 10)).rounded(), width: width, height: height)
        let menu = ActionPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        menu.backgroundColor = .clear
        menu.isOpaque = false
        menu.hasShadow = true
        menu.isReleasedWhenClosed = false
        menu.hidesOnDeactivate = false
        menu.level = .popUpMenu
        menu.animationBehavior = .none
        let host = NSHostingView(rootView: ActionsView(model: self))
        host.sizingOptions = []
        menu.contentView = host
        panel = menu
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(dismiss), name: name, object: window)
        }
        window.addChildWindow(menu, ordered: .above)
        menu.orderFrontRegardless()
        Spoken.say("Actions for " + title + ". " + actions.items[0].title, in: host)
    }

    @objc func dismiss() {
        guard let panel else { return }
        NotificationCenter.default.removeObserver(self)
        self.panel = nil
        stopRecording()
        stopNaming()
        owner?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentView = nil
        owner = nil
        list = ActionList(title: "")
    }

    func choose(_ index: Int) {
        let options = matches
        guard options.indices.contains(index) else { return }
        let item = options[index]
        if let target = item.aliasID {
            aliasText = AliasStore.shared.aliases.alias(for: target) ?? ""
            error = nil
            naming = target
            if let view = panel?.contentView { Spoken.say("Type an alias. Return to save, Escape to cancel.", in: view) }
        } else if let id = item.shortcutID {
            recording = id
            ItemShortcuts.shared.suspend()
            if let view = panel?.contentView { Spoken.say("Press a keyboard shortcut. Escape to cancel.", in: view) }
        } else {
            dismiss()
            item.perform()
        }
    }

    func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        error = nil
        ItemShortcuts.shared.resume()
    }

    /// For screenshots: "Set Alias=tt" chooses the action and types into it.
    func choose(titled text: String) {
        let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
        guard let prefix = parts.first, let index = matches.firstIndex(where: { $0.title.hasPrefix(prefix) }) else { return }
        choose(index)
        if naming != nil, parts.count > 1 { aliasText = parts[1] }
    }

    func stopNaming() {
        guard naming != nil else { return }
        naming = nil
        aliasText = ""
        error = nil
    }

    private func name(_ event: NSEvent) {
        guard let target = naming else { return }
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        switch event.keyCode {
        case 53: stopNaming()
        case 36, 76:
            guard !event.isARepeat else { return }
            let saved = aliasText
            error = AliasStore.shared.set(saved, for: target)
            if let error, let view = panel?.contentView { Spoken.say(error, in: view) }
            if error == nil {
                dismiss()
                ActionList.notify(saved.isEmpty ? "Alias removed" : "Alias set to “\(Aliases.normalize(saved))”")
            }
        case 51:
            if flags.contains(.command) { aliasText = "" } else if !aliasText.isEmpty { aliasText.removeLast() }
            error = nil
        default:
            guard flags.isEmpty, let text = event.characters?.lowercased(), !text.isEmpty,
                  text.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }), aliasText.count < 16 else { return }
            aliasText += text
            error = nil
        }
    }

    private func record(_ event: NSEvent) {
        guard let id = recording, !event.isARepeat else { return }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53, flags.isEmpty { stopRecording(); return }
        guard !flags.subtracting(.shift).isEmpty else {
            error = "Include Command, Option or Control."
            return
        }
        let combo = KeyCombo(keyCode: event.keyCode, flags: flags)
        error = ItemShortcuts.shared.assign(combo, to: id)
        if let error, let view = panel?.contentView { Spoken.say(error, in: view) }
        if error == nil {
            dismiss()
            ActionList.notify("Shortcut set to " + combo.display)
        }
    }
}

private final class ActionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct ActionsView: View {
    let model: ActionMenu

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "command").foregroundStyle(QuicklyStyle.secondary)
                Text(model.title).font(.instrument(size: 14, weight: .semibold)).lineLimit(1)
                Spacer()
                Button { model.dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(QuicklyStyle.secondary).accessibilityLabel("Close actions")
            }.padding(.horizontal, 16).frame(height: 46)
            Divider()
            if model.naming != nil {
                VStack(spacing: 11) {
                    Text("Type an alias").font(.instrument(size: 16, weight: .semibold))
                    Text(model.aliasText.isEmpty ? " " : model.aliasText)
                        .font(.system(size: 17, weight: .medium, design: .monospaced))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(QuicklyStyle.subtle, in: .rect(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(QuicklyStyle.accent.opacity(0.44)))
                        .accessibilityLabel("Alias").accessibilityValue(model.aliasText)
                    Text(model.error ?? "Typing it in Quickly puts this first. Return saves. Leave it empty to remove.")
                        .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    Button("Cancel") { model.stopNaming() }.buttonStyle(ActionStyle())
                }.padding(.horizontal, 22).padding(.vertical, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.recording != nil {
                VStack(spacing: 12) {
                    Image(systemName: "keyboard").font(.instrument(size: 24))
                    Text("Press a shortcut").font(.instrument(size: 16, weight: .semibold))
                    Text(model.error ?? "Use ⌘, ⌥ or ⌃ with a key.").foregroundStyle(QuicklyStyle.secondary)
                        .multilineTextAlignment(.center)
                    Button("Cancel") { model.stopRecording() }.buttonStyle(ActionStyle())
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let matches = model.matches
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(matches.indices, id: \.self) { i in
                                MenuActionRow(item: matches[i], selected: model.selection == i) { model.choose(i) }.id(i)
                            }
                            if matches.isEmpty { Text("No matching actions").foregroundStyle(QuicklyStyle.secondary).padding() }
                        }
                    }
                    .onChange(of: model.selection) { _, i in proxy.scrollTo(i) }
                    .onChange(of: model.filter) { _, _ in proxy.scrollTo(0) }
                }.padding(.horizontal, 7).padding(.vertical, 6)
                Divider()
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                    Text(model.filter.isEmpty ? "Type to filter" : model.filter).lineLimit(1).truncationMode(.head)
                    Spacer()
                    Text("↑ ↓").fixedSize()
                    Text("↩").fixedSize()
                }.font(.instrument(size: 12, weight: .medium)).foregroundStyle(QuicklyStyle.secondary)
                    .padding(.horizontal, 16).frame(height: 38)
            }
        }
        .font(.instrument(size: 13)).foregroundStyle(QuicklyStyle.ink).buttonStyle(.plain)
        .background(QuicklyStyle.canvas)
        .clipShape(.rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(QuicklyStyle.ink.opacity(0.21)))
    }
}

private struct MenuActionRow: View {
    let item: ActionList.Item
    let selected: Bool
    let perform: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 11) {
                MovingSymbol(name: item.symbol, isSelected: selected).frame(width: 19).foregroundStyle(QuicklyStyle.secondary)
                Text(item.title).lineLimit(1).fontWeight(.medium)
                Spacer()
                Text(item.detail).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            }
            .padding(.horizontal, 10).frame(height: 37)
            .background(selected ? QuicklyStyle.selection : hovered ? QuicklyStyle.subtle : .clear, in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

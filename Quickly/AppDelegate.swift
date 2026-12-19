import AppKit
import QuicklyKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var catalog: AppCatalog!
    private var launcher: LauncherController!
    private var emoji: EmojiStore!
    private var hotkeys: HotkeyCenter!
    private var emojiHotkeys: HotkeyCenter!
    private var settings: SettingsWindowController!
    private var statusItem: NSStatusItem!

    static let supportFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Quickly", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static func millisecondsSinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return 0 }
        let start = info.kp_proc.p_starttime
        var now = timeval()
        gettimeofday(&now, nil)
        return Double(now.tv_sec - start.tv_sec) * 1000 + Double(now.tv_usec - start.tv_usec) / 1000
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildMainMenu()
        catalog = AppCatalog(supportFolder: Self.supportFolder)
        emoji = EmojiStore(supportFolder: Self.supportFolder)
        launcher = LauncherController(catalog: catalog, emoji: emoji)
        hotkeys = HotkeyCenter(key: "launcherHotkey", default: .optionSpace) { [weak self] time in
            self?.launcher.toggle(.launcher, at: time)
        }
        // The same keys macOS uses for its Emoji & Symbols viewer. A
        // system-wide shortcut is handled before any app's menus, so this
        // picker opens instead.
        emojiHotkeys = HotkeyCenter(key: "emojiHotkey", default: .controlCommandSpace) { [weak self] time in
            self?.launcher.toggle(.emoji, at: time)
        }
        settings = SettingsWindowController(hotkeys: hotkeys, emojiHotkeys: emojiHotkeys, emoji: emoji)
        buildStatusItem()
        // For scripts/shot.sh and the benchmark: `open Quickly.app --args --debug-commands`.
        if CommandLine.arguments.contains("--debug-commands") {
            DebugCommands.install(launcher: launcher)
            DebugCommands.log(String(format: "launch: ready %.0f ms after the process started, hotkey %@ %@, emoji hotkey %@ %@",
                                     Self.millisecondsSinceProcessStart(), hotkeys.combo.display,
                                     hotkeys.isRegistered ? "registered" : "NOT registered", emojiHotkeys.combo.display,
                                     emojiHotkeys.isRegistered ? "registered" : "NOT registered"))
        }
    }

    /// Never shown (the app has no menu bar), but without an Edit menu the
    /// text field wouldn't get Command-V, Command-A and friends.
    private func buildMainMenu() {
        let main = NSMenu()
        let app = NSMenuItem()
        app.submenu = NSMenu()
        app.submenu?.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.submenu?.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.submenu?.addItem(withTitle: "Quit Quickly", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(app)
        let edit = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = editMenu
        main.addItem(edit)
        NSApp.mainMenu = main
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "hare.fill", accessibilityDescription: "Quickly")
        let menu = NSMenu()
        menu.delegate = self
        let open = menu.addItem(withTitle: "Open Quickly", action: #selector(openLauncher), keyEquivalent: "")
        open.target = self
        open.tag = 1
        let openEmoji = menu.addItem(withTitle: "Open Emoji Picker", action: #selector(openEmojiPicker), keyEquivalent: "")
        openEmoji.target = self
        openEmoji.tag = 2
        menu.addItem(.separator())
        menu.addItem(withTitle: "Check Claude Code", action: #selector(checkClaude), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Quickly", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func openSettings() {
        settings.show()
    }

    func showSettingsForDebug() -> Int {
        settings.show()
        return settings.windowNumber
    }

    /// Phase 0 of the plan: one structured call to Claude Code, with a clear
    /// message for each way it can fail.
    @objc private func checkClaude() {
        Task {
            let outcome = ClaudeService.describe(await ClaudeService.shared.check())
            let alert = NSAlert()
            alert.messageText = outcome.title
            alert.informativeText = outcome.message
            NSApp.activate()
            alert.runModal()
        }
    }

    @objc private func openLauncher() {
        launcher.show(.launcher)
    }

    @objc private func openEmojiPicker() {
        launcher.show(.emoji)
    }
}

extension AppDelegate: NSMenuDelegate {
    /// Shows the current shortcuts beside the two "Open" items.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for (tag, title, center) in [(1, "Open Quickly", hotkeys!), (2, "Open Emoji Picker", emojiHotkeys!)] {
            let label = NSMutableAttributedString(string: title)
            label.append(NSAttributedString(string: "    " + center.combo.display, attributes: [.foregroundColor: NSColor.tertiaryLabelColor]))
            menu.item(withTag: tag)?.attributedTitle = label
        }
    }
}

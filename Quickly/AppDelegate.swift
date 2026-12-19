import AppKit
import QuicklyKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var catalog: AppCatalog!
    private var launcher: LauncherController!
    private var hotkey: Hotkey?
    private var statusItem: NSStatusItem!

    static let supportFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Quickly", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildMainMenu()
        catalog = AppCatalog(supportFolder: Self.supportFolder)
        launcher = LauncherController(catalog: catalog)
        registerHotkey()
        buildStatusItem()
        // For scripts/shot.sh and the benchmark: `open Quickly.app --args --debug-commands`.
        if CommandLine.arguments.contains("--debug-commands") {
            DebugCommands.install(launcher: launcher)
        }
    }

    private func registerHotkey() {
        hotkey = Hotkey(.optionSpace) { [weak self] time in
            self?.launcher.toggle(at: time)
        }
    }

    /// Never shown (the app has no menu bar), but without an Edit menu the
    /// text field wouldn't get Command-V, Command-A and friends.
    private func buildMainMenu() {
        let main = NSMenu()
        let app = NSMenuItem()
        app.submenu = NSMenu()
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
        let open = menu.addItem(withTitle: "Open Quickly", action: #selector(openLauncher), keyEquivalent: " ")
        open.keyEquivalentModifierMask = [.option]
        open.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Quickly", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func openLauncher() {
        launcher.show()
    }
}

import AppKit
import QuicklyKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var catalog: AppCatalog!
    private var launcher: LauncherController!
    private var emoji: EmojiStore!
    private var hotkeys: HotkeyCenter!
    private var emojiHotkeys: HotkeyCenter!
    private(set) var clipboardHotkeys: HotkeyCenter!
    var launcherHotkeys: HotkeyCenter? { hotkeys }
    var pickerHotkeys: HotkeyCenter? { emojiHotkeys }
    private var settings: SettingsWindowController!
    private var statusItem: NSStatusItem!
    private var statusTimer: Timer?
    private var statusStep = 0
    private var shownLight: (light: StatusLight, step: Int)?
    /// Failures the open menu is showing, which count as seen when it closes.
    private var listedTroubles: [String] = []
    private var quitSignal: DispatchSourceSignal?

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

    /// A .quicklyskill file was double-clicked, or dropped on the app.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if url.scheme?.lowercased() == QuicklyLink.scheme {
            if let link = QuicklyLink(url) { follow(link) }
            return
        }
        ReviewWindowController.shared.show(importing: url)
    }

    /// Shows what a quickly:// link asks for. A link only ever shows something. It never picks a row.
    func follow(_ link: QuicklyLink, counted: Bool = true) {
        guard launcher != nil else { return }
        if counted { Usage.record(.linkFollowed) }
        switch link {
        case .launcher(let text): text.isEmpty ? launcher.show() : launcher.open(typed: text)
        case .windows(let text): launcher.open(typed: text.isEmpty ? "windows " : "windows " + text)
        case .emoji: launcher.show(.emoji)
        case .clipboard: launcher.show(.clipboard)
        case .settings: showPreferences(home: false)
        case .skills: SkillsBrowserController.shared.show()
        case .usage: UsageWindowController.shared.show()
        }
    }

    @objc private func closePanel(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { PanelHost.shared.close(id) }
    }

    @objc private func openActivity() {
        SkillsBrowserController.shared.showActivity()
    }

    @objc private func watchBuild(_ sender: NSMenuItem) {
        SkillsBrowserController.shared.showActivity(jobID: sender.representedObject as? String)
    }

    @objc private func openUsage() {
        UsageWindowController.shared.show()
    }

    @objc private func openSkills() {
        SkillsBrowserController.shared.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        SkillCenter.shared.stopEverything()
        CommandCenter.shared.stopAll()
        UsageStore.shared.flush()
        ClipboardStore.shared.flush()
    }

    var statusItemFrame: NSRect { statusItem.button?.window?.frame ?? .zero }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        (Appearance(rawValue: UserDefaults.standard.string(forKey: Appearance.key) ?? "") ?? .system).apply()
        // `kill` and logging out end the app with a signal, which skips
        // applicationWillTerminate. Turn it into a normal quit, so running
        // skills are stopped on the way out.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        quitSignal = source
        let isFirstLaunch = WelcomeWindowController.isFirstLaunch(supportFolder: Self.supportFolder)
        buildMainMenu()
        // Starts the daily update check in a release copy.
        _ = Updates.shared
        catalog = AppCatalog(supportFolder: Self.supportFolder)
        emoji = EmojiStore(supportFolder: Self.supportFolder)
        launcher = LauncherController(catalog: catalog, emoji: emoji)
        hotkeys = HotkeyCenter(key: "launcherHotkey", default: .optionSpace, onRelease: { [weak self] _ in
            self?.launcher.shortcutReleased()
        }) { [weak self] time in
            self?.launcher.shortcutPressed(at: time)
            WelcomeWindowController.shared.shortcutPressed()
        }
        // The same keys macOS uses for its Emoji & Symbols viewer. A
        // system-wide shortcut is handled before any app's menus, so this
        // picker opens instead.
        emojiHotkeys = HotkeyCenter(key: "emojiHotkey", default: .controlCommandSpace) { [weak self] time in
            self?.launcher.toggle(.emoji, at: time)
        }
        clipboardHotkeys = HotkeyCenter(key: "clipboardHotkey", default: .controlShiftV) { [weak self] time in
            self?.launcher.toggle(.clipboard, at: time)
        }
        clipboardHotkeys.isOn = ClipboardStore.shared.enabled
        ClipboardStore.shared.onEnabled = { [weak self] in self?.clipboardHotkeys.isOn = $0 }
        ClipboardStore.shared.start()
        ItemShortcuts.shared.connect(launcher: hotkeys, emoji: emojiHotkeys, clipboard: clipboardHotkeys) { [weak self] target in
            self?.launcher.hideNow()
            switch target {
            case .skill(let skill):
                // A shortcut works on what's selected too, without opening the launcher.
                guard skill.manifest.selectionField != nil, TextSelection.isEnabled, let app = TextSelection.source else {
                    return SkillCenter.shared.launch(skill)
                }
                TextSelection.read(from: app) { SkillCenter.shared.launch(skill, selection: $0?.text) }
            case .app(let item): self?.catalog.open(item, query: "")
            case .mac(let command): MacControl.shared.perform(command)
            }
        }
        settings = SettingsWindowController(launcher: launcher, hotkeys: hotkeys, emojiHotkeys: emojiHotkeys, clipboardHotkeys: clipboardHotkeys, emoji: emoji)
        launcher.onHome = { [weak self] in self?.settings.showHome() }
        launcher.onTheme = { [weak self] request in self?.settings.showTheme(request) }
        Task {
            if let filter = try? await HomeFocus.current {
                HomeStore.shared.focusID = filter.layout.flatMap { UUID(uuidString: $0.id) }
            }
        }
        ActionMenu.shared.install { [weak self] window in self?.showActions(in: window) }
        buildStatusItem()
        SkillCenter.shared.showReview = { ReviewWindowController.shared.show(job: $0) }
        SkillCenter.shared.observe { [weak self] in self?.skillsChanged() }
        launcher.onListening = { [weak self] in self?.updateStatus() }
        // Skills left waiting last time count from the start.
        skillsChanged()
        // Open the normal review without running the skill or granting any reads.
        if let flag = CommandLine.arguments.firstIndex(of: "--review-widget"),
           let id = CommandLine.arguments.dropFirst(flag + 1).first,
           let skill = SkillCenter.shared.skills.first(where: { $0.id == id }) {
            SkillWidgets.shared.add(skill, layoutID: HomeStore.shared.activeID)
        }
        if isFirstLaunch { showWelcome() }
        // For scripts/shot.sh and the benchmark: `open Quickly.app --args --debug-commands`.
        if CommandLine.arguments.contains("--debug-commands") {
            DebugCommands.install(launcher: launcher)
            DebugCommands.log(String(format: "launch: ready %.0f ms after the process started, hotkey %@ %@, emoji hotkey %@ %@",
                                     Self.millisecondsSinceProcessStart(), hotkeys.combo.display,
                                     hotkeys.isRegistered ? "registered" : "NOT registered", emojiHotkeys.combo.display,
                                     emojiHotkeys.isRegistered ? "registered" : "NOT registered"))
        }
    }

    private func showActions(in window: NSWindow) {
        guard window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        if window.windowNumber == launcher.windowNumber { launcher.showActions(); return }
        let menu: ActionList?
        if window.delegate === SkillsBrowserController.shared {
            menu = SkillsBrowserController.shared.focusedActions
        } else if window is ReviewPanel, let model = ReviewWindowController.shared.model {
            menu = .review(model)
        } else if let session = PanelHost.shared.open.first(where: { $0.window === window }) {
            menu = .panel(session)
        } else if window.delegate === AnswerWindowController.shared {
            menu = AnswerWindowController.shared.actions
        } else if window.windowNumber == settings.windowNumber {
            menu = .general()
        } else { return }
        ActionMenu.shared.show(menu ?? .general(), in: window)
    }

    func showWelcome() {
        WelcomeWindowController.shared.show(launcher: launcher, hotkeys: hotkeys, emojiHotkeys: emojiHotkeys, clipboardHotkeys: clipboardHotkeys)
    }

    func showConnections(_ request: String) {
        Connections.shared.incoming = request
        Connections.shared.openID = UUID()
        settings.show()
    }

    func showPreferences(home: Bool) {
        if home { settings.showHome() } else { settings.show() }
    }

    /// Never shown (the app has no menu bar), but without an Edit menu the
    /// text field wouldn't get Command-V, Command-A and friends.
    private func buildMainMenu() {
        let main = NSMenu()
        let app = NSMenuItem()
        app.submenu = NSMenu()
        app.submenu?.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.submenu?.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.submenu?.addItem(withTitle: "Quit Quickly", action: #selector(quitQuickly), keyEquivalent: "q").target = self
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
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = NSFont.instrument(ofSize: 12, weight: .medium)
        let menu = NSMenu()
        menu.delegate = self
        let open = menu.addItem(withTitle: "Open Quickly", action: #selector(openLauncher), keyEquivalent: "")
        open.target = self
        open.tag = 1
        let openEmoji = menu.addItem(withTitle: "Open Emoji Picker", action: #selector(openEmojiPicker), keyEquivalent: "")
        openEmoji.target = self
        openEmoji.tag = 2
        let openClips = menu.addItem(withTitle: "Open Clipboard History", action: #selector(openClipboard), keyEquivalent: "")
        openClips.target = self
        openClips.tag = 3
        menu.addItem(.separator())
        menu.addItem(withTitle: "Activity…", action: #selector(openActivity), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Skills…", action: #selector(openSkills), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Usage…", action: #selector(openUsage), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Check Claude Code", action: #selector(checkClaude), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        if Updates.isOn {
            let updates = menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
            updates.target = self
            updates.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Quickly", action: #selector(quitQuickly), keyEquivalent: "q").target = self
        for (action, symbol) in [(#selector(openLauncher), "magnifyingglass"), (#selector(openEmojiPicker), "face.smiling"),
                                 (#selector(openClipboard), "doc.on.clipboard"),
                                 (#selector(openSkills), "bolt"), (#selector(openActivity), "waveform.path.ecg"), (#selector(openUsage), "chart.bar"),
                                 (#selector(checkClaude), "terminal"),
                                 (#selector(openSettings), "gearshape"), (#selector(quitQuickly), "power")] {
            menu.items.first { $0.action == action }?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        statusItem.menu = menu
    }

    @objc private func quitQuickly() { LauncherCommand.quit.perform() }
    @objc private func checkForUpdates() { Updates.shared.check() }

    @objc private func openSettings() {
        settings.show()
    }

    // MARK: Skills in the menu bar

    /// The icon says what Quickly is doing, and a waiting skill puts its
    /// countdown beside it. The clock only ticks while something is moving;
    /// the rest of the time nothing runs.
    private func skillsChanged() {
        let center = SkillCenter.shared
        let moving = center.running.contains { $0.endsAt != nil }
            || (!center.building.isEmpty && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if moving, statusTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.statusTick() }
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            statusTimer = timer
        } else if !moving {
            statusTimer?.invalidate()
            statusTimer = nil
        }
        updateStatus()
    }

    private func statusTick() {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { statusStep = (statusStep + 1) % StatusMark.steps }
        updateStatus()
    }

    private func updateStatus() {
        let center = SkillCenter.shared
        let next = center.running.filter { $0.endsAt != nil }.min { $0.endsAt! < $1.endsAt! }
        let title = next?.countdown.map { " " + $0 } ?? ""
        if statusItem.button?.title != title { statusItem.button?.title = title }
        let light = StatusLight(listening: launcher.isListening, broken: !center.troubles.isEmpty, countdown: next?.fractionLeft,
                                building: !center.building.isEmpty, waiting: !center.waiting.isEmpty || !center.asking.isEmpty)
        launcher.showStatus(light)
        // Only a build's ring turns, so nothing else needs a new picture each second.
        let step = light.ring == .building ? statusStep : 0
        if shownLight?.light != light || shownLight?.step != step {
            if shownLight?.light.label != light.label { DebugCommands.log("status light: \(light.label)") }
            shownLight = (light, step)
            statusItem.button?.image = StatusMark.image(size: 18, light: light, step: step)
            statusItem.button?.toolTip = light.label
            statusItem.button?.setAccessibilityLabel(light.label)
        }
        if let menu = statusItem.menu, next != nil { refreshSkillItems(in: menu) }
    }

    private static let skillItemTag = 100

    /// Rebuilds the menu's top section: running skills with Cancel, builds
    /// in progress, and finished builds waiting for a look.
    private func refreshSkillItems(in menu: NSMenu) {
        for item in menu.items where item.tag == Self.skillItemTag { menu.removeItem(item) }
        var items: [NSMenuItem] = []
        func header(_ title: String) {
            let item = NSMenuItem.sectionHeader(title: title)
            items.append(item)
        }
        func action(_ title: String, _ selector: Selector, id: String, indent: Int = 0) {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.indentationLevel = indent
            items.append(item)
        }
        func line(_ title: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            items.append(item)
        }
        let center = SkillCenter.shared
        if !center.running.isEmpty {
            header("Running")
            for run in center.running {
                line(run.summary + (run.countdown.map { "  (\($0) left)" } ?? ""))
                action("Cancel", #selector(cancelRun(_:)), id: run.id, indent: 1)
            }
        }
        if !PanelHost.shared.open.isEmpty {
            header("Open Panels")
            for panel in PanelHost.shared.open {
                line(panel.summary)
                action("Close", #selector(closePanel(_:)), id: panel.id, indent: 1)
            }
        }
        if !center.building.isEmpty {
            header("Building")
            for job in center.building {
                action("Watch “\(job.request.shortened(to: 36))”  ·  " + job.status, #selector(watchBuild(_:)), id: job.id)
                action("Cancel", #selector(cancelBuild(_:)), id: job.id, indent: 1)
            }
        }
        if !center.troubles.isEmpty {
            header("Didn’t Work")
            for trouble in center.troubles.prefix(4) {
                action(trouble.title.shortened(to: 52), #selector(showTrouble(_:)), id: trouble.id)
            }
        }
        if !center.waiting.isEmpty || !center.asking.isEmpty {
            header("Waiting for You")
            for job in center.asking {
                action("Answer: " + (job.question?.text ?? job.request).shortened(to: 52), #selector(answerBuild(_:)), id: job.id)
            }
            for job in center.waiting {
                action("Review: " + (job.title ?? job.request.shortened(to: 44)), #selector(reviewJob(_:)), id: job.id)
            }
        }
        if !items.isEmpty { items.append(.separator()) }
        for (index, item) in items.enumerated() {
            item.tag = Self.skillItemTag
            menu.insertItem(item, at: index)
        }
    }

    @objc private func cancelRun(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { SkillCenter.shared.cancelRun(id) }
    }

    @objc private func cancelBuild(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { SkillCenter.shared.cancelBuild(id) }
    }

    @objc private func answerBuild(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { launcher.answer(id) }
    }

    @objc private func showTrouble(_ sender: NSMenuItem) {
        SkillsBrowserController.shared.showActivity(row: sender.representedObject as? String)
    }

    @objc private func reviewJob(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { SkillCenter.shared.review(id) }
    }

    func showSettingsForDebug(home: Bool = false) -> Int {
        if home { settings.showHome() } else { settings.show() }
        return settings.windowNumber
    }

    /// Phase 0 of the plan: one structured call to Claude Code, with a clear
    /// message for each way it can fail.
    @objc private func checkClaude() {
        Task {
            let outcome = ClaudeService.describe(await ClaudeService.shared.check())
            AnswerWindowController.shared.show(question: outcome.title, answer: outcome.message)
        }
    }

    @objc private func openLauncher() {
        launcher.show(.launcher)
    }

    @objc private func openClipboard() {
        launcher.show(.clipboard)
    }

    @objc private func openEmojiPicker() {
        launcher.show(.emoji)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        listedTroubles = SkillCenter.shared.troubles.map(\.id)
    }

    /// Reading the menu is enough: the ring mends itself afterward.
    func menuDidClose(_ menu: NSMenu) {
        let seen = listedTroubles
        listedTroubles = []
        // The menu's own action comes after this, so let it go first.
        DispatchQueue.main.async { SkillCenter.shared.clearTroubles(seen) }
    }

    /// Shows the current shortcuts beside the two "Open" items.
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshSkillItems(in: menu)
        for (tag, title, center) in [(1, "Open Quickly", hotkeys!), (2, "Open Emoji Picker", emojiHotkeys!), (3, "Open Clipboard History", clipboardHotkeys!)] {
            let label = NSMutableAttributedString(string: title)
            label.append(NSAttributedString(string: "    " + center.combo.display, attributes: [.foregroundColor: NSColor.tertiaryLabelColor]))
            menu.item(withTag: tag)?.attributedTitle = label
            menu.item(withTag: tag)?.isHidden = !center.isOn
        }
    }
}

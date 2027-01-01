import AVFoundation
import AppKit
import ServiceManagement
import QuicklyKit
import SwiftUI

/// The Settings window. SwiftUI is fine here: nothing in it is on the
/// launcher's hot path, and it isn't loaded until the window opens.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let launcher: LauncherController
    private var transition: SettingsTransition?
    private var window: NSWindow?
    private let themes = ThemeEditor()
    private let hotkeys: HotkeyCenter
    private let emojiHotkeys: HotkeyCenter
    private let clipboardHotkeys: HotkeyCenter
    private let emoji: EmojiStore

    init(launcher: LauncherController, hotkeys: HotkeyCenter, emojiHotkeys: HotkeyCenter, clipboardHotkeys: HotkeyCenter, emoji: EmojiStore) {
        self.launcher = launcher
        self.hotkeys = hotkeys
        self.emojiHotkeys = emojiHotkeys
        self.clipboardHotkeys = clipboardHotkeys
        self.emoji = emoji
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// For the sweep when its colors change.
    private(set) static weak var window: NSWindow?

    var windowNumber: Int { window?.windowNumber ?? 0 }

    func showHome() {
        HomeStore.shared.editingID = HomeStore.shared.activeID
        HomeStore.shared.openID = UUID()
        show()
    }

    func showTheme(_ request: String) {
        themes.open(request)
        show()
    }

    func show() {
        let mouse = NSEvent.mouseLocation
        transition?.finish()
        transition = nil
        let screen = launcher.visibleScreen ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if window == nil {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsPlacement.contentSize),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = "Quickly Settings"
            window.isReleasedWhenClosed = false
            window.delegate = self
            let host = NSHostingController(rootView: SettingsView(hotkeys: hotkeys, emojiHotkeys: emojiHotkeys, clipboardHotkeys: clipboardHotkeys, emoji: emoji, themes: themes, launcher: launcher))
            // AppKit owns the outer size. A later SwiftUI layout pass must not
            // expand a window that has already been fitted to a small screen.
            host.sizingOptions = []
            window.contentViewController = host
            self.window = window
            Self.window = window
        }
        if let screen { place(in: screen.visibleFrame) }
        guard let window else { return }
        if !window.isVisible, !window.isMiniaturized, let origin = launcher.settingsOrigin() {
            window.animationBehavior = .none
            transition = SettingsTransition(from: origin, to: window)
            launcher.hideNow()
            transition?.present()
        } else {
            launcher.hide()
            window.animationBehavior = .default
            window.showInFront()
        }
    }

    func windowWillClose(_ notification: Notification) { transition?.finish() }
    func windowDidResignKey(_ notification: Notification) { transition?.finish() }

    @objc private func displaysChanged() {
        transition?.finish()
        guard let window, window.isVisible, let screen = window.screen ?? NSScreen.main else { return }
        place(in: screen.visibleFrame)
    }

    private func place(in visibleFrame: NSRect) {
        guard let window else { return }
        // On first open the full-size content view has no title-bar inset yet.
        let content = NSRect(origin: .zero, size: SettingsPlacement.contentSize)
        let outer = NSWindow.frameRect(forContentRect: content, styleMask: [.titled, .closable])
        let frame = SettingsPlacement.frame(in: visibleFrame, titleBarHeight: outer.height - content.height)
        window.setFrame(frame, display: window.isVisible)
    }
}

struct SettingsView: View {
    let hotkeys: HotkeyCenter
    let emojiHotkeys: HotkeyCenter
    let clipboardHotkeys: HotkeyCenter
    let emoji: EmojiStore
    let themes: ThemeEditor
    let launcher: LauncherController
    @State private var combo: KeyCombo
    @State private var hotkeyNote = ""
    @State private var emojiCombo: KeyCombo
    @State private var emojiHotkeyNote = ""
    @State private var clipboardCombo: KeyCombo
    @State private var tone: Int
    @State private var canPaste = Paster.isAllowed
    @Bindable private var history = LauncherHistory.shared
    @Bindable private var usage = UsageStore.shared
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginNote = ""
    @State private var updatesAutomatically = Updates.shared.automatic
    @State private var claudePath = ClaudeService.shared.pathOverride
    @State private var claudeStatus = "Looking for Claude Code…"
    @State private var checkResult: (title: String, message: String)?
    @State private var isChecking = false
    @AppStorage(SkillCenter.modelKey) private var buildModel = "sonnet"
    @AppStorage(SkillCenter.fallbackKey) private var usesFallback = true
    @AppStorage(SkillCenter.budgetKey) private var buildBudget = 3.0
    @State private var trustedSkills: [Skill] = []
    @AppStorage(TextSelection.key) private var editsSelection = true
    @AppStorage(SkillsBrowserController.editorKey) private var editorPath = ""

    init(hotkeys: HotkeyCenter, emojiHotkeys: HotkeyCenter, clipboardHotkeys: HotkeyCenter, emoji: EmojiStore, themes: ThemeEditor, launcher: LauncherController) {
        self.hotkeys = hotkeys
        self.emojiHotkeys = emojiHotkeys
        self.clipboardHotkeys = clipboardHotkeys
        self.emoji = emoji
        self.themes = themes
        self.launcher = launcher
        _combo = State(initialValue: hotkeys.combo)
        _emojiCombo = State(initialValue: emojiHotkeys.combo)
        _clipboardCombo = State(initialValue: clipboardHotkeys.combo)
        _tone = State(initialValue: emoji.defaultTone)
    }

    /// - Returns: a note to show when the shortcut couldn't be used, or "".
    private func record(_ new: KeyCombo, for center: HotkeyCenter) -> String {
        if let problem = ItemShortcuts.shared.conflict(new) { return problem }
        for (other, name) in [(hotkeys, "Quickly"), (emojiHotkeys, "the emoji picker"), (clipboardHotkeys, "your clipboard history")]
        where other !== center && other.isOn && new == other.combo { return "\(new.display) already opens \(name)." }
        return center.change(to: new) ? "" : "\(new.display) is in use by another app."
    }

    enum Page: String, CaseIterable {
        case guide = "What It Does"
        case search = "Search", home = "Home", dictation = "Dictation", emoji = "Emoji", clipboard = "Clipboard", skills = "Skills", connections = "Connections"
        case general = "General", themes = "Themes", claude = "Claude Code"

        /// The sidebar, in order. What Quickly does comes before how it's set up.
        static let groups: [(title: String?, pages: [Page])] = [
            (nil, [.guide]),
            ("Features", [.search, .home, .dictation, .emoji, .clipboard, .skills, .connections]),
            ("Setup", [.general, .themes, .claude])
        ]

        var symbol: String {
            switch self {
            case .guide: "lightbulb"
            case .general: "slider.horizontal.3"
            case .search: "magnifyingglass"
            case .home: "house"
            case .themes: "paintpalette"
            case .dictation: "waveform"
            case .emoji: "face.smiling"
            case .clipboard: "doc.on.clipboard"
            case .skills: "bolt"
            case .connections: "link"
            case .claude: "terminal"
            }
        }

        var subtitle: String {
            switch self {
            case .guide: "Everything Quickly can do, with examples to try."
            case .general: "The shortcut that opens Quickly, its look and your history."
            case .search: "Find apps and files, or send a search to the web."
            case .home: "What you see when Quickly opens, before you type."
            case .themes: "Change Quickly’s colors, font and corners."
            case .dictation: "Talk instead of typing. Your voice stays on this Mac."
            case .emoji: "Find an emoji and put it in the app you’re using."
            case .clipboard: "Find something you copied earlier and paste it again."
            case .skills: "Small jobs you describe and Claude writes a script for."
            case .connections: "Let Quickly read from online services you use."
            case .claude: "Writes your skills. Search, emoji and dictation work without it."
            }
        }
    }

    /// Set before the window first opens to start on another page.
    static var startPage: String?
    @State private var page = Page(rawValue: SettingsView.startPage ?? "") ?? .guide
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < SettingsPlacement.contentSize.width || proxy.size.height < 490
            HStack(spacing: 0) {
                if !compact {
                    sidebar
                    Divider().ignoresSafeArea()
                }
                VStack(spacing: 0) {
                    if compact { compactNavigation }
                    ScrollView(proxy.size.width < 436 ? [.horizontal, .vertical] : .vertical) {
                        pageContent
                            .frame(minWidth: 400, maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, compact ? 18 : 28)
                            .padding(.vertical, compact ? 14 : 22)
                    }
                    .id(page)
                }
            }
        }
        .quicklyWindow()
        .onChange(of: themes.openID, initial: true) { _, id in
            if id != nil { page = .themes }
        }
        .onChange(of: HomeStore.shared.openID, initial: true) { _, id in
            if id != nil { page = .home }
        }
        .onChange(of: Connections.shared.openID, initial: true) { _, id in
            if id != nil { page = .connections }
        }
        .onChange(of: appearance) { _, value in AppearanceSweep.around(SettingsWindowController.window) { value.apply() } }
        .task { await refreshStatus() }
        .onAppear { loadTrusted() }
        .onChange(of: page) { _, _ in loadTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard (notification.object as? NSWindow)?.title == "Quickly Settings" else { return }
            canPaste = Paster.isAllowed
            microphone = AVCaptureDevice.authorizationStatus(for: .audio)
            loadTrusted()
        }
    }

    private var compactNavigation: some View {
        HStack {
            Menu {
                ForEach(Page.allCases, id: \.self) { item in
                    Button(item.rawValue, systemImage: item.symbol) { page = item }
                }
            } label: {
                HStack(spacing: 7) {
                    Label(page.rawValue, systemImage: page.symbol)
                    Image(systemName: "chevron.down").font(.instrument(size: 11))
                }
            }
            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Settings page")
            Spacer()
            Button("Open Skills", systemImage: "arrow.up.right.square") { SkillsBrowserController.shared.show() }
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(QuicklyStyle.subtle)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 9) {
                Image(nsImage: QuicklyStyle.mark(size: 20)).foregroundStyle(QuicklyStyle.accent)
                Text("Quickly").font(.instrument(size: 16, weight: .semibold))
            }
            .padding(.leading, 10).padding(.bottom, 12)
            ForEach(Page.groups, id: \.pages) { group in
                if let title = group.title {
                    Text(title.uppercased()).font(.label(size: 10.5)).tracking(1.6).foregroundStyle(QuicklyStyle.secondary)
                        .padding(.leading, 10).padding(.top, 11).padding(.bottom, 2)
                        .accessibilityLabel(title).accessibilityAddTraits(.isHeader)
                }
                ForEach(group.pages, id: \.self) { sidebarRow($0) }
            }
            Spacer(minLength: 4)
            Button { SkillsBrowserController.shared.show() } label: {
                Label("Open Skills", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(ActionStyle(kind: .row))
        }
        .padding(12).padding(.top, 10).frame(width: 182)
        .background(QuicklyStyle.subtle.ignoresSafeArea())
    }

    private func sidebarRow(_ item: Page) -> some View {
        Button { page = item } label: {
            HStack(spacing: 9) {
                Image(systemName: item.symbol).foregroundStyle(QuicklyStyle.accent).frame(width: 18)
                Text(item.rawValue)
                Spacer()
            }
            .font(.instrument(size: 13, weight: item == page ? .semibold : .medium))
            .contentShape(Rectangle())
        }
        .buttonStyle(ActionStyle(kind: .row))
        .background {
            // Dict's selected row: a small lit panel.
            if item == page {
                RoundedRectangle(cornerRadius: 9).fill(QuicklyStyle.selection)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(QuicklyStyle.accent.opacity(0.42)))
                    .shadow(color: QuicklyStyle.accent.opacity(0.18), radius: 6)
            }
        }
        .accessibilityAddTraits(item == page ? .isSelected : [])
    }

    private var pageContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeading(symbol: page.symbol, title: page.rawValue, subtitle: page.subtitle)
                .padding(.bottom, 6)
            switch page {
            case .guide:
                GuideSettings(launcherCombo: combo.display, emojiCombo: emojiCombo.display, clipboardCombo: clipboardCombo.display,
                              type: { launcher.showExample($0) }, openEmoji: { launcher.showExample(nil) },
                              openClipboard: { launcher.showExample(nil, mode: .clipboard) }, goTo: { page = $0 })
            case .general: general
            case .search: search
            case .home: HomeSettings()
            case .themes: ThemeSettings(editor: themes)
            case .dictation: dictation
            case .emoji: emojiSettings
            case .clipboard:
                ClipboardSettings(combo: clipboardCombo, canPaste: canPaste) { new in
                    let problem = record(new, for: clipboardHotkeys)
                    clipboardCombo = clipboardHotkeys.combo
                    return problem
                }
            case .skills: skills
            case .connections: ConnectionSettings()
            case .claude: claude
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionTitle(title)
            VStack(alignment: .leading, spacing: 11, content: content).groupPanel()
        }
    }

    private func note(_ message: String) -> some View {
        Text(message).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var general: some View {
        section("Launcher") {
            SettingRow("Open Quickly") {
                ShortcutRecorder(combo: combo) { new in
                    hotkeyNote = record(new, for: hotkeys)
                    combo = hotkeys.combo
                }
            }
            if !hotkeyNote.isEmpty { Label(hotkeyNote, systemImage: "exclamationmark.triangle.fill").fontWeight(.medium) }
            note("To use ⌘Space, first turn off the Spotlight shortcut in System Settings → Keyboard → Keyboard Shortcuts.")
            Divider()
            SettingRow("Appearance") {
                ChoiceBar(selection: $appearance, items: Appearance.allCases.map { ($0.rawValue, $0) })
                    .help("System follows your Mac’s light or dark appearance.")
            }
            Divider()
            SettingRow("Open at login") {
                Toggle(isOn: $opensAtLogin) { EmptyView() }.accessibilityLabel("Open at login")
                    .onChange(of: opensAtLogin) { _, wanted in setOpensAtLogin(wanted) }
            }
            if !loginNote.isEmpty { note(loginNote) }
        }
        section("Terminal commands") {
            SettingRow("Terminal app") {
                ChoiceBar(selection: Binding(get: { TerminalStore.shared.current.id }, set: { TerminalStore.shared.choose($0) }),
                          items: TerminalStore.shared.installed.map { ($0.name, $0.id) })
            }
            note("Start a search with ! to run a command: “!git status”. Commands that need you at the keyboard open in this app.")
        }
        section("Launcher history") {
            SettingRow("Remember submitted searches") {
                Toggle(isOn: $history.enabled) { EmptyView() }.accessibilityLabel("Remember submitted searches")
            }
            note("Press ↑ to recall the last \(LauncherHistory.limit) entries saved on this Mac. Press ↓ to return to your draft. Answers you copy are kept too: type “calc history” to get one back. Turning this off clears both.")
            if history.enabled {
                SettingRow(history.entries.count == 1 ? "1 saved entry" : "\(history.entries.count) saved entries") {
                    Button("Clear history") { history.clear() }.disabled(history.entries.isEmpty)
                }
                let answers = CalculationStore.shared.history.entries.count
                SettingRow(answers == 1 ? "1 saved answer" : "\(answers) saved answers") {
                    Button("Clear answers") { CalculationStore.shared.clear() }.disabled(answers == 0)
                }
            }
        }
        .onChange(of: history.enabled) { _, on in if !on { CalculationStore.shared.clear() } }
        section("Updates") {
            SettingRow("Quickly " + Updates.version) {
                if Updates.isOn {
                    Button("Check for Updates…") { Updates.shared.check() }
                } else {
                    Text("Local build").foregroundStyle(.secondary)
                }
            }
            if Updates.isOn {
                SettingRow("Check for updates automatically") {
                    Toggle(isOn: $updatesAutomatically) { EmptyView() }.accessibilityLabel("Check for updates automatically")
                }
                .onChange(of: updatesAutomatically) { _, on in Updates.shared.automatic = on }
            } else {
                note("You built this copy yourself, so it doesn’t update itself. Run make install for the latest.")
            }
        }
        section("Your settings") {
            SettingRow("Move Quickly to another Mac") {
                Button("Import…") { SettingsTransfer.importAfterAsking() }
                Button("Export…") { SettingsTransfer.export() }
            }
            note("The file holds your snippets, quicklinks, web searches, aliases, shortcuts, themes, Home and the switches here. It leaves out your history, usage, clipboard, connections and which skills you trust. Skills are shared from the Skills window.")
        }
        section("Usage") {
            SettingRow("Count what I use") {
                Toggle(isOn: $usage.enabled) { EmptyView() }.accessibilityLabel("Count what I use")
            }
            note("Quickly counts things like apps opened and skills run, and shows them by month and year. It keeps the names of apps, skills and emoji, never what you type. The counts stay on this Mac.")
            SettingRow("Monthly and yearly reports") {
                Button("Clear…") { UsageWindowController.clearAfterAsking() }.disabled(usage.log.isEmpty)
                Button("Open Usage") { UsageWindowController.shared.show() }
            }
        }
        section("Health") {
            SettingRow("Permissions, Claude Code and shortcuts") {
                Button("Open Health Check") { HealthWindowController.shared.show() }
            }
        }
    }

    @ViewBuilder private var search: some View {
        FallbackSettings()
        SnippetSettings()
        section("Things you looked for") {
            SettingRow("Remember searches that found nothing") {
                Toggle(isOn: Binding(get: { MissStore.shared.enabled }, set: { MissStore.shared.enabled = $0 })) { EmptyView() }
                    .accessibilityLabel("Remember searches that found nothing")
            }
            note("The list stays on this Mac and shows up in the Skills window, where you can build a skill from any of them. Turning this off clears it.")
        }
        section("Selected text") {
            SettingRow("Use the text I’ve selected") {
                Toggle(isOn: $editsSelection) { EmptyView() }.accessibilityLabel("Use the text I’ve selected")
            }
            note("Select text in any app, open Quickly and type a change, like “fix the grammar”. You see the result before anything is replaced. Skills that take selected text get it filled in, and you see it before they run.")
            if let reason = AppleRouterModel.unavailableReason { Label(reason, systemImage: "exclamationmark.triangle.fill").fontWeight(.medium) }
            if !canPaste { Button("Accessibility Settings ↗") { Paster.openAccessibilitySettings() } }
            note("Edits use Apple’s on-device model, so the text never leaves this Mac. A skill gets it only when you run the skill. Quickly never saves your selection.")
        }
        section("File search") {
            SettingRow("Documents, Desktop and Downloads") {
                Button("Privacy Settings ↗") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                }
            }
            note("Quickly searches your home folder by filename. To include protected folders, allow Quickly under Full Disk Access.")
        }
    }

    @ViewBuilder private var dictation: some View {
        let model = SpeechModel.shared
        section("Voice input") {
            SettingRow("Hold to dictate") { Text(combo.display).fontWeight(.semibold).padding(7).plate() }
            note(combo == .optionSpace
                 ? "Tap ⌥Space to search. Keep holding Space to dictate, then release it to finish."
                 : "Tap to open Quickly or hold the shortcut and speak. Release the key to finish.")
            Divider()
            SettingRow("Hands-free dictation") { Text("⌘D").fontWeight(.semibold).padding(7).plate() }
            note("With Quickly open, press ⌘D or click the microphone. Speak when you see Listening. Press ⌘D again to finish or Esc to cancel. Recording stops after 90 seconds.")
            Divider()
            SettingRow("Microphone") {
                switch microphone {
                case .authorized: Label("Allowed", systemImage: "checkmark.circle")
                case .notDetermined:
                    Button("Allow Microphone…") {
                        Task {
                            _ = await AVCaptureDevice.requestAccess(for: .audio)
                            microphone = AVCaptureDevice.authorizationStatus(for: .audio)
                        }
                    }
                default: Button("Privacy Settings ↗", action: Dictation.openPrivacy)
                }
            }
        }
        section("Speech model") {
            SettingRow("Parakeet Ultra") {
                if let progress = model.progress { Text(progress).monospacedDigit() }
                else if model.installed && model.failure == nil { Label("Installed", systemImage: "checkmark.circle") }
                else {
                    Button(model.failure == nil ? "Download" : "Retry") {
                        Task { try? await model.prepare() }
                    }
                }
            }
            if let error = model.failure { note(error) }
            note("The model downloads once (about 630 MB). Audio stays on this Mac. Quickly inserts the transcript into the search field for you to review.")
        }
    }

    @ViewBuilder private var emojiSettings: some View {
        section("Picker") {
            SettingRow("Open the emoji picker") {
                ShortcutRecorder(combo: emojiCombo) { new in
                    emojiHotkeyNote = record(new, for: emojiHotkeys)
                    emojiCombo = emojiHotkeys.combo
                }
            }
            if !emojiHotkeyNote.isEmpty { Label(emojiHotkeyNote, systemImage: "exclamationmark.triangle.fill").fontWeight(.medium) }
            Divider()
            SettingRow("Default skin tone") {
                ChoiceBar(selection: $tone, items: ["👋", "👋🏻", "👋🏼", "👋🏽", "👋🏾", "👋🏿"].enumerated().map { ($1, $0) })
                    .onChange(of: tone) { _, new in emoji.defaultTone = new }
            }
            note("Press ⌥Return in the picker to change one emoji’s tone, or choose a person, woman or man.")
        }
        section("Paste into apps") {
            SettingRow("Accessibility") {
                if canPaste { Label("Allowed", systemImage: "checkmark.circle") }
                else { Button("Accessibility Settings ↗") { Paster.openAccessibilitySettings() } }
            }
            note(canPaste ? "Quickly pastes into the frontmost app and restores your clipboard."
                 : "Until you allow Accessibility access, Quickly copies the emoji for you to paste.")
        }
    }

    @ViewBuilder private var skills: some View {
        BuildSummary()
        section("Build") {
            SettingRow("Claude model") {
                ChoiceBar(selection: $buildModel, items: [("Sonnet", "sonnet"), ("Opus", "opus"), ("Haiku", "haiku")])
            }
            SettingRow("Limit per build") {
                ChoiceBar(selection: $buildBudget, items: [("$1", 1), ("$3", 3), ("$5", 5), ("$10", 10)])
            }
            Divider()
            SettingRow("Script editor") {
                Text(editorPath.isEmpty ? "System default" : URL(fileURLWithPath: editorPath).deletingPathExtension().lastPathComponent)
                    .lineLimit(1)
                Button("Choose…") { chooseEditor() }
                if !editorPath.isEmpty { Button("Reset") { editorPath = "" } }
            }
        }
        section("Matching") {
            note(AppleRouterModel.unavailableReason ?? "Apple’s on-device model matches requests to saved skills.")
            SettingRow("Check with Claude when unsure") {
                Toggle(isOn: $usesFallback) { EmptyView() }.accessibilityLabel("Check with Claude when unsure")
            }
            note("Claude can take a second look when Apple’s model can’t match a request to a saved skill. Turn this off to match offline.")
        }
        section("Trusted skills") {
            if trustedSkills.isEmpty { Text("No trusted skills").foregroundStyle(QuicklyStyle.secondary) }
            else {
                ForEach(trustedSkills, id: \.id) { skill in
                    SettingRow(skill.manifest.title) {
                        Button("Stop Trusting") {
                            SkillCenter.shared.setTrusted(false, skill)
                            loadTrusted()
                        }
                    }
                }
                Button("Stop Trusting All") {
                    SkillCenter.shared.untrustAll()
                    loadTrusted()
                }
            }
            note("Trusted skills run immediately when their inputs are ready. Editing a skill turns trust off.")
        }
    }

    private var claude: some View {
        section("Command line") {
            Text(claudeStatus).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            TextField("Path", text: $claudePath, prompt: Text("Find claude automatically"))
                .inputStyle().onSubmit { savePath() }
            HStack {
                Button(isChecking ? "Checking…" : "Check Claude Code") { runCheck() }
                    .buttonStyle(ActionStyle(kind: .primary)).disabled(isChecking)
                if isChecking { ProgressView().controlSize(.small) }
            }
            if let checkResult {
                Text(checkResult.title).fontWeight(.semibold)
                note(checkResult.message).textSelection(.enabled)
            }
            note("Quickly runs the claude command you installed and signed in to. It never sees your sign-in.")
        }
    }

    private func setOpensAtLogin(_ wanted: Bool) {
        do {
            if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginNote = ""
        } catch {
            loginNote = "Couldn't change this: \(error.localizedDescription)"
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func chooseEditor() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.message = "Choose the app that opens a skill's script."
        if panel.runModal() == .OK, let url = panel.url { editorPath = url.path }
    }

    private func loadTrusted() {
        trustedSkills = SkillCenter.shared.skills.filter { SkillCenter.shared.isTrusted($0) }
    }

    private func savePath() {
        ClaudeService.shared.pathOverride = claudePath.trimmingCharacters(in: .whitespaces)
        Task { await refreshStatus() }
    }

    private func refreshStatus() async {
        switch await ClaudeService.shared.locate() {
        case .success(let path): claudeStatus = "Found at " + (path as NSString).abbreviatingWithTildeInPath
        case .failure: claudeStatus = "Not found"
        }
    }

    private func runCheck() {
        savePath()
        isChecking = true
        checkResult = nil
        Task {
            checkResult = ClaudeService.describe(await ClaudeService.shared.check())
            isChecking = false
        }
    }
}

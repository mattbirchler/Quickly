import AppKit
import ServiceManagement
import QuicklyKit
import SwiftUI

/// The Settings window. SwiftUI is fine here: nothing in it is on the
/// launcher's hot path, and it isn't loaded until the window opens.
final class SettingsWindowController {
    private var window: NSWindow?
    private let hotkeys: HotkeyCenter
    private let emojiHotkeys: HotkeyCenter
    private let emoji: EmojiStore

    init(hotkeys: HotkeyCenter, emojiHotkeys: HotkeyCenter, emoji: EmojiStore) {
        self.hotkeys = hotkeys
        self.emojiHotkeys = emojiHotkeys
        self.emoji = emoji
    }

    var windowNumber: Int { window?.windowNumber ?? 0 }

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 500),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Quickly Settings"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: SettingsView(hotkeys: hotkeys, emojiHotkeys: emojiHotkeys, emoji: emoji))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    let hotkeys: HotkeyCenter
    let emojiHotkeys: HotkeyCenter
    let emoji: EmojiStore
    @State private var combo: KeyCombo
    @State private var hotkeyNote = ""
    @State private var emojiCombo: KeyCombo
    @State private var emojiHotkeyNote = ""
    @State private var tone: Int
    @State private var canPaste = Paster.isAllowed
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginNote = ""
    @State private var claudePath = ClaudeService.shared.pathOverride
    @State private var claudeStatus = "Looking for Claude Code…"
    @State private var checkResult: (title: String, message: String)?
    @State private var isChecking = false
    @AppStorage(SkillCenter.modelKey) private var buildModel = "sonnet"
    @AppStorage(SkillCenter.fallbackKey) private var usesFallback = true
    @AppStorage(SkillCenter.budgetKey) private var buildBudget = 3.0
    @State private var trustedSkills: [Skill] = []
    @AppStorage(SkillsBrowserController.editorKey) private var editorPath = ""

    init(hotkeys: HotkeyCenter, emojiHotkeys: HotkeyCenter, emoji: EmojiStore) {
        self.hotkeys = hotkeys
        self.emojiHotkeys = emojiHotkeys
        self.emoji = emoji
        _combo = State(initialValue: hotkeys.combo)
        _emojiCombo = State(initialValue: emojiHotkeys.combo)
        _tone = State(initialValue: emoji.defaultTone)
    }

    /// Both shortcuts stand down while one is being recorded, so pressing
    /// the other's keys records them instead of opening the launcher.
    private func suspendShortcuts() {
        hotkeys.suspend()
        emojiHotkeys.suspend()
    }

    private func resumeShortcuts() {
        hotkeys.resume()
        emojiHotkeys.resume()
    }

    /// - Returns: a note to show when the shortcut couldn't be used, or "".
    private func record(_ new: KeyCombo, for center: HotkeyCenter, other: HotkeyCenter, otherName: String) -> String {
        defer { resumeShortcuts() }
        if new == other.combo { return "\(new.display) already opens \(otherName)." }
        return center.change(to: new) ? "" : "\(new.display) is in use by another app."
    }

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                Form {
                Section("Launcher") {
                    LabeledContent("Open Quickly") {
                        ShortcutRecorder(combo: combo, onStart: suspendShortcuts, onCancel: resumeShortcuts) { new in
                            hotkeyNote = record(new, for: hotkeys, other: emojiHotkeys, otherName: "the emoji picker")
                            combo = hotkeys.combo
                        }
                    }
                    if !hotkeyNote.isEmpty {
                        Text(hotkeyNote).font(.callout).foregroundStyle(.red)
                    }
                    Toggle("Open at login", isOn: $opensAtLogin)
                        .onChange(of: opensAtLogin) { _, wanted in setOpensAtLogin(wanted) }
                    if !loginNote.isEmpty {
                        Text(loginNote).font(.callout).foregroundStyle(.secondary)
                    }
                    Text("Spotlight keeps Command-Space. To free that shortcut, turn it off in System Settings > Keyboard > Keyboard Shortcuts > Spotlight.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Section("Files") {
                    LabeledContent("Documents, Desktop and Downloads") {
                        Button("Open Privacy Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                        }
                    }
                    Text("Quickly finds files by name anywhere in your home folder. macOS hides these three folders from it until you turn on Quickly under Full Disk Access.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                }
                .formStyle(.grouped)
            }
            Tab("Emoji", systemImage: "face.smiling") {
                Form {
                Section("Emoji") {
                    LabeledContent("Open the emoji picker") {
                        ShortcutRecorder(combo: emojiCombo, onStart: suspendShortcuts, onCancel: resumeShortcuts) { new in
                            emojiHotkeyNote = record(new, for: emojiHotkeys, other: hotkeys, otherName: "Quickly")
                            emojiCombo = emojiHotkeys.combo
                        }
                    }
                    if !emojiHotkeyNote.isEmpty {
                        Text(emojiHotkeyNote).font(.callout).foregroundStyle(.red)
                    }
                    Picker("Skin tone", selection: $tone) {
                        ForEach(Array(["👋", "👋🏻", "👋🏼", "👋🏽", "👋🏾", "👋🏿"].enumerated()), id: \.offset) { index, hand in
                            Text(hand).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: tone) { _, new in emoji.defaultTone = new }
                    LabeledContent("Paste into apps") {
                        if canPaste {
                            Text("Allowed")
                        } else {
                            Button("Open Accessibility Settings") { Paster.openAccessibilitySettings() }
                        }
                    }
                    Text(canPaste
                         ? "Picking an emoji pastes it into the app in front and puts your clipboard back. Option-Return picks a skin tone for one emoji."
                         : "Until Quickly is allowed under Accessibility, picking an emoji copies it and you paste it yourself.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                }
                .formStyle(.grouped)
            }
            Tab("Skills", systemImage: "bolt") {
                Form {
                Section("Skills") {
                    Picker("Build skills with", selection: $buildModel) {
                        Text("Sonnet").tag("sonnet")
                        Text("Opus").tag("opus")
                        Text("Haiku").tag("haiku")
                    }
                    Picker("Most a build can use", selection: $buildBudget) {
                        Text("$1").tag(1.0)
                        Text("$3").tag(3.0)
                        Text("$5").tag(5.0)
                        Text("$10").tag(10.0)
                    }
                    LabeledContent("Open scripts in") {
                        HStack {
                            Text(editorPath.isEmpty ? "The default text editor" : ((editorPath as NSString).lastPathComponent as NSString).deletingPathExtension)
                                .foregroundStyle(.secondary)
                            Button("Choose…") { chooseEditor() }
                            if !editorPath.isEmpty { Button("Reset") { editorPath = "" } }
                        }
                    }
                    LabeledContent("Matching", value: AppleRouterModel.unavailableReason ?? "Apple’s on-device model")
                    Toggle("Check with Claude when unsure", isOn: $usesFallback)
                    Text("Apple’s model matches what you type to a saved skill, on this Mac. When it doesn’t find one, Claude takes a second look before a new skill is built. Turn this off to match fully offline.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if trustedSkills.isEmpty {
                        LabeledContent("Trusted skills", value: "None")
                    } else {
                        ForEach(trustedSkills, id: \.id) { skill in
                            LabeledContent(skill.manifest.title) {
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
                    Text("A trusted skill runs after a short countdown instead of asking first. Any change to the skill turns trust off.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                }
                .formStyle(.grouped)
            }
            Tab("Claude Code", systemImage: "sparkles") {
                Form {
                Section("Claude Code") {
                    LabeledContent("Status", value: claudeStatus)
                    TextField("Path", text: $claudePath, prompt: Text("Found automatically"))
                        .onSubmit { savePath() }
                    HStack {
                        Button(isChecking ? "Checking…" : "Check Claude Code") { runCheck() }
                            .disabled(isChecking)
                        if isChecking { ProgressView().controlSize(.small) }
                    }
                    if let checkResult {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(checkResult.title).font(.headline)
                            Text(checkResult.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Text("Quickly runs the claude command you installed and signed in to. It never sees your sign-in.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                }
                .formStyle(.grouped)
            }
        }
        .frame(width: 520, height: 500)
        .task { await refreshStatus() }
        .onAppear { loadTrusted() }
        .task {
            // The permission changes in System Settings, not here, so look again now and then.
            while !Task.isCancelled {
                canPaste = Paster.isAllowed
                try? await Task.sleep(for: .seconds(1))
            }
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

/// A button that shows a shortcut and, once clicked, takes the next key
/// combination pressed as the new one.
private struct ShortcutRecorder: NSViewRepresentable {
    let combo: KeyCombo
    let onStart: () -> Void
    let onCancel: () -> Void
    let onChange: (KeyCombo) -> Void

    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.update(combo: combo, onStart: onStart, onCancel: onCancel, onChange: onChange)
        return button
    }

    func updateNSView(_ button: RecorderButton, context: Context) {
        button.update(combo: combo, onStart: onStart, onCancel: onCancel, onChange: onChange)
    }
}

final class RecorderButton: NSButton {
    private var combo = KeyCombo.optionSpace
    private var onStart: () -> Void = {}
    private var onCancel: () -> Void = {}
    private var onChange: (KeyCombo) -> Void = { _ in }
    private var monitor: Any?

    func update(combo: KeyCombo, onStart: @escaping () -> Void, onCancel: @escaping () -> Void, onChange: @escaping (KeyCombo) -> Void) {
        self.combo = combo
        self.onStart = onStart
        self.onCancel = onCancel
        self.onChange = onChange
        bezelStyle = .rounded
        target = self
        action = #selector(toggleRecording)
        if monitor == nil { title = combo.display }
    }

    @objc private func toggleRecording() {
        if monitor != nil { return stop(cancelled: true) }
        title = "Type a shortcut"
        onStart()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53, flags.isEmpty {
                stop(cancelled: true)
            } else if !flags.subtracting(.shift).isEmpty {
                // A shortcut needs Command, Option or Control, or it would
                // swallow ordinary typing everywhere.
                let new = KeyCombo(keyCode: event.keyCode, flags: flags)
                stop(cancelled: false)
                onChange(new)
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop(cancelled: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        title = combo.display
        if cancelled { onCancel() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, monitor != nil { stop(cancelled: true) }
    }
}

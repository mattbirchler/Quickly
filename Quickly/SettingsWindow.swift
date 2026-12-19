import AppKit
import ServiceManagement
import SwiftUI

/// The Settings window. SwiftUI is fine here: nothing in it is on the
/// launcher's hot path, and it isn't loaded until the window opens.
final class SettingsWindowController {
    private var window: NSWindow?
    private let hotkeys: HotkeyCenter

    init(hotkeys: HotkeyCenter) {
        self.hotkeys = hotkeys
    }

    var windowNumber: Int { window?.windowNumber ?? 0 }

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Quickly Settings"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: SettingsView(hotkeys: hotkeys))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    let hotkeys: HotkeyCenter
    @State private var combo: KeyCombo
    @State private var hotkeyNote = ""
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginNote = ""
    @State private var claudePath = ClaudeService.shared.pathOverride
    @State private var claudeStatus = "Looking for Claude Code…"
    @State private var checkResult: (title: String, message: String)?
    @State private var isChecking = false

    init(hotkeys: HotkeyCenter) {
        self.hotkeys = hotkeys
        _combo = State(initialValue: hotkeys.combo)
    }

    var body: some View {
        Form {
            Section("Launcher") {
                LabeledContent("Open Quickly") {
                    ShortcutRecorder(combo: combo, onStart: { hotkeys.suspend() }, onCancel: { hotkeys.resume() }) { new in
                        if hotkeys.change(to: new) {
                            combo = new
                            hotkeyNote = ""
                        } else {
                            hotkeyNote = "\(new.display) is in use by another app."
                        }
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
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .task { await refreshStatus() }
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

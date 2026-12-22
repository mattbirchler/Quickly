import AppKit
import Observation
import QuicklyKit
import ServiceManagement
import SwiftUI

/// The first thing a new install shows: the shortcut, one permission and
/// three things to try. It opens by itself once, and from Settings after that.
@Observable
final class WelcomeModel {
    fileprivate(set) var pressed = false
    fileprivate(set) var canPaste = Paster.isAllowed
    fileprivate(set) var tried: Set<String> = []
    var combo: KeyCombo
    var note = ""

    init(combo: KeyCombo) { self.combo = combo }
}

final class WelcomeWindowController: NSObject, NSWindowDelegate {
    static let shared = WelcomeWindowController()
    private static let key = "welcomed"
    private var window: NSWindow?
    private var model: WelcomeModel?
    private var permissionTimer: Timer?

    /// Call before anything writes to the support folder. True once, on a
    /// Mac where Quickly hasn't been used. An older install that never saw
    /// this has files there, and is left alone.
    static func isFirstLaunch(supportFolder: URL) -> Bool {
        guard !UserDefaults.standard.bool(forKey: key) else { return false }
        UserDefaults.standard.set(true, forKey: key)
        return !["frecency.json", "usage.json", "run-history.json"].contains {
            FileManager.default.fileExists(atPath: supportFolder.appendingPathComponent($0).path)
        }
    }

    func show(launcher: LauncherController, hotkeys: HotkeyCenter, emojiHotkeys: HotkeyCenter, clipboardHotkeys: HotkeyCenter) {
        if window?.isVisible != true {
            let model = WelcomeModel(combo: hotkeys.combo)
            if !hotkeys.isRegistered { model.note = "\(hotkeys.combo.display) is in use by another app. Click it to pick a different one." }
            let view = WelcomeView(model: model, record: { new in
                if let problem = ItemShortcuts.shared.conflict(new) { model.note = problem }
                else if new == emojiHotkeys.combo { model.note = "\(new.display) already opens the emoji picker." }
                else if new == clipboardHotkeys.combo { model.note = "\(new.display) already opens your clipboard history." }
                else if hotkeys.change(to: new) {
                    model.combo = new
                    model.note = ""
                    model.pressed = false
                } else { model.note = "\(new.display) is in use by another app." }
            }, type: { text in
                model.tried.insert(text)
                launcher.showExample(text)
            }, done: { [weak self] in self?.window?.close() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Welcome to Quickly"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
            self.model = model
            // macOS doesn't say when Accessibility is allowed, so look while this is open.
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let model = self?.model, model.canPaste != Paster.isAllowed else { return }
                    model.canPaste = Paster.isAllowed
                }
            }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            permissionTimer = timer
        }
        window?.showInFront()
    }

    var windowNumber: Int { window?.windowNumber ?? 0 }

    func shortcutPressed() { model?.pressed = true }

    func windowWillClose(_ notification: Notification) {
        permissionTimer?.invalidate()
        permissionTimer = nil
        model = nil
        window = nil
    }
}

private struct WelcomeView: View {
    let model: WelcomeModel
    let record: (KeyCombo) -> Void
    let type: (String) -> Void
    let done: () -> Void
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginNote = ""

    private static let examples: [(text: String, title: String, detail: String)] = [
        ("saf", "Open an app", "Type a few letters and press Return."),
        ("3pm London", "Get an answer", "Times, dates, math, units and money."),
        ("left half", "Move a window", "Or lock, sleep, change the volume and more."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 13) {
                Image(nsImage: QuicklyStyle.mark(size: 40)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to Quickly").font(.instrument(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text("Press a shortcut, type what you want, press Return.").foregroundStyle(QuicklyStyle.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 11) {
                step(done: model.pressed, title: "Your shortcut",
                     detail: model.note.isEmpty ? (model.pressed ? "That’s it. It works in any app." : "Press it now to try it, or click it to change it.") : model.note) {
                    ShortcutRecorder(combo: model.combo, onChange: record)
                }
                Divider()
                step(done: model.canPaste, title: "Accessibility",
                     detail: model.canPaste ? "Quickly can paste for you and move windows." : "Lets Quickly paste for you and move windows. Everything else works without it.") {
                    if !model.canPaste { Button("Open Settings") { Paster.askOnce(); Paster.openAccessibilitySettings() } }
                }
                Divider()
                step(done: opensAtLogin, title: "Open at login", detail: loginNote.isEmpty ? "So the shortcut is always ready." : loginNote) {
                    Toggle(isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin)) { EmptyView() }.accessibilityLabel("Open at login")
                }
            }
            .groupPanel()
            Text("Try these").font(.instrument(size: 13, weight: .semibold)).padding(.leading, 2).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 11) {
                ForEach(Self.examples, id: \.text) { example in
                    if example.text != Self.examples.first?.text { Divider() }
                    step(done: model.tried.contains(example.text), title: example.title, detail: example.detail) {
                        Button { type(example.text) } label: {
                            Text(example.text).font(.system(size: 12, weight: .medium, design: .monospaced))
                        }
                        .help("Opens Quickly with this typed")
                        .accessibilityLabel("Try “\(example.text)”")
                    }
                }
            }
            .groupPanel()
            HStack {
                Text("Settings lists everything else Quickly does.").font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                Spacer()
                Button("Done", action: done).buttonStyle(ActionStyle(kind: .primary)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .quicklyWindow()
    }

    private func step(done: Bool, title: String, detail: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 11) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.system(size: 15))
                .foregroundStyle(done ? QuicklyStyle.accent : QuicklyStyle.secondary).frame(width: 20)
                .accessibilityLabel(done ? "Done" : "Not done")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            control().fixedSize()
        }
        .accessibilityElement(children: .contain)
    }

    private func setOpensAtLogin(_ wanted: Bool) {
        do {
            if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginNote = ""
        } catch {
            loginNote = "Couldn’t change this: \(error.localizedDescription)"
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

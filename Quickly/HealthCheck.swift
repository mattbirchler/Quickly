import AppKit
import AVFoundation
import Observation
import QuicklyKit
import SwiftUI

/// Everything Quickly needs from the Mac, on one screen: each permission,
/// Claude Code, and the shortcuts. Type "doctor" in the launcher.
@Observable
final class HealthModel {
    enum State { case good, optional, problem, checking }

    struct Item: Identifiable {
        let id: String
        var state: State
        var title: String
        var detail: String
        var fixLabel: String?
        var fix: (() -> Void)?
    }

    private(set) var items: [Item] = []
    private var claude: (state: State, detail: String) = (.checking, "Checking…")
    private var signIn: (state: State, detail: String) = (.checking, "Checking…")
    private var checking = false

    var problems: Int { items.filter { $0.state == .problem }.count }

    /// The parts that cost nothing to read. Called whenever the window comes forward.
    func refresh() {
        let delegate = NSApp.delegate as? AppDelegate
        var list: [Item] = []
        for (id, name, center) in [("hotkey", "Open Quickly", delegate?.launcherHotkeys), ("emoji", "Open the emoji picker", delegate?.pickerHotkeys),
                                   ("clipboard", "Open clipboard history", delegate?.clipboardHotkeys)] {
            guard let center, center.isOn else { continue }
            list.append(center.isRegistered
                ? Item(id: id, state: .good, title: name, detail: "\(center.combo.display) is registered.")
                : Item(id: id, state: .problem, title: name, detail: "\(center.combo.display) is in use by another app. Choose a different shortcut.",
                       fixLabel: "Change Shortcut") { delegate?.showPreferences(home: false) })
        }
        let broken = ItemShortcuts.shared.unavailable.count
        if broken > 0 {
            list.append(Item(id: "items", state: .problem, title: "App and skill shortcuts",
                             detail: broken == 1 ? "1 shortcut couldn’t be registered. Another app may be using it."
                                                 : "\(broken) shortcuts couldn’t be registered. Another app may be using them.",
                             fixLabel: "Open Skills") { SkillsBrowserController.shared.show() })
        }
        list.append(Paster.isAllowed
            ? Item(id: "accessibility", state: .good, title: "Accessibility", detail: "Quickly can paste emoji and text into the app in front.")
            : Item(id: "accessibility", state: .problem, title: "Accessibility",
                   detail: "Without it, Quickly copies emoji for you to paste yourself.", fixLabel: "Open Settings", fix: Paster.openAccessibilitySettings))
        if ClipboardStore.shared.enabled, ClipboardStore.shared.isDenied {
            list.append(Item(id: "pasteboard", state: .problem, title: "Clipboard",
                             detail: "macOS isn’t letting Quickly read what you copy, so nothing new is saved.", fixLabel: "Open Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") { NSWorkspace.shared.open(url) }
            })
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            list.append(Item(id: "microphone", state: .good, title: "Microphone", detail: "Dictation can hear you."))
        case .notDetermined:
            list.append(Item(id: "microphone", state: .optional, title: "Microphone", detail: "Only needed for dictation.", fixLabel: "Allow") { [weak self] in
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    self?.refresh()
                }
            })
        default:
            list.append(Item(id: "microphone", state: .optional, title: "Microphone", detail: "Turned off. Only needed for dictation.",
                             fixLabel: "Open Settings", fix: Dictation.openPrivacy))
        }
        let protected = FileManager.default.isReadableFile(atPath: NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db")
        list.append(protected
            ? Item(id: "files", state: .good, title: "Full Disk Access", detail: "File search covers Documents, Desktop and Downloads.")
            : Item(id: "files", state: .optional, title: "Full Disk Access", detail: "Optional. Lets file search look inside protected folders.", fixLabel: "Open Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
            })
        let openClaude = { delegate?.showPreferences(home: false) }
        list.append(Item(id: "claude", state: claude.state, title: "Claude Code", detail: claude.detail,
                         fixLabel: claude.state == .problem ? "Set Path" : nil, fix: claude.state == .problem ? { openClaude() } : nil))
        list.append(Item(id: "signin", state: signIn.state, title: "Claude sign-in", detail: signIn.detail,
                         fixLabel: signIn.state == .problem ? "Check Again" : nil, fix: signIn.state == .problem ? { [weak self] in self?.checkClaude() } : nil))
        items = list
    }

    /// Finds `claude`, then makes one tiny call to prove it's signed in.
    func checkClaude() {
        guard !checking else { return }
        checking = true
        claude = (.checking, "Looking for the claude command…")
        signIn = (.checking, "Waiting…")
        refresh()
        Task {
            switch await ClaudeService.shared.locate() {
            case .failure(let failure):
                claude = (.problem, failure.message.firstLine)
                signIn = (.problem, "Quickly can’t check until it finds Claude Code.")
            case .success(let path):
                claude = (.good, "Found at " + (path as NSString).abbreviatingWithTildeInPath)
                signIn = (.checking, "Asking Claude for a short reply…")
                refresh()
                switch await ClaudeService.shared.check() {
                case .success(let check): signIn = (.good, String(format: "Signed in. Claude answered in %.1f seconds.", check.seconds))
                case .failure(let failure): signIn = (.problem, failure.title + ". " + failure.message.firstLine)
                }
            }
            checking = false
            refresh()
        }
    }
}

final class HealthWindowController: NSObject, NSWindowDelegate {
    static let shared = HealthWindowController()
    private var window: NSWindow?
    private let model = HealthModel()

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: HealthView(model: model)))
            window.title = "Health Check"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.setContentSize(NSSize(width: 520, height: 640))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        model.refresh()
        model.checkClaude()
        window?.showInFront()
    }

    func windowDidBecomeKey(_ notification: Notification) { model.refresh() }
}

private struct HealthView: View {
    let model: HealthModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeading(symbol: "stethoscope", title: "Health Check",
                            subtitle: model.problems == 0 ? "Everything Quickly needs is in place."
                                : model.problems == 1 ? "1 thing needs your attention." : "\(model.problems) things need your attention.")
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.vertical, 10) }
                        row(item)
                    }
                }.groupPanel()
                Text("Quickly rechecks permissions when you come back to this window.")
                    .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            }
            .padding(28)
        }
        .quicklyWindow()
    }

    private func row(_ item: HealthModel.Item) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Group {
                switch item.state {
                case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .optional: Image(systemName: "minus.circle").foregroundStyle(QuicklyStyle.secondary)
                case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .checking: ProgressView().controlSize(.small)
                }
            }
            .font(.system(size: 15)).frame(width: 20, height: 20)
            .accessibilityLabel(item.state == .good ? "Good" : item.state == .problem ? "Needs attention" : item.state == .optional ? "Optional" : "Checking")
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.instrument(size: 13, weight: .semibold))
                Text(item.detail).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if let label = item.fixLabel, let fix = item.fix {
                Button(label, action: fix).buttonStyle(ActionStyle(kind: item.state == .problem ? .primary : .secondary))
            }
        }
        .accessibilityElement(children: .contain)
    }
}

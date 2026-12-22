import QuicklyKit
import SwiftUI

struct ClipboardSettings: View {
    let combo: KeyCombo
    let canPaste: Bool
    /// Returns what's wrong with the shortcut, or "".
    let record: (KeyCombo) -> String
    @Bindable private var store = ClipboardStore.shared
    @State private var problem = ""

    init(combo: KeyCombo, canPaste: Bool, record: @escaping (KeyCombo) -> String) {
        self.combo = combo
        self.canPaste = canPaste
        self.record = record
    }

    var body: some View {
        section("History") {
            SettingRow("Remember what I copy") {
                Toggle(isOn: Binding(get: { store.enabled }, set: turn)) { EmptyView() }.accessibilityLabel("Remember what I copy")
            }
            note("Text, links and images, plus the names of files you copy. It all stays on this Mac.")
            if store.enabled {
                Divider()
                SettingRow("Open clipboard history") { ShortcutRecorder(combo: combo) { problem = record($0) } }
                if !problem.isEmpty { Label(problem, systemImage: "exclamationmark.triangle.fill").fontWeight(.medium) }
                Divider()
                SettingRow("Keep copies for a") {
                    ChoiceBar(selection: $store.lifetime, items: ClipLifetime.allCases.map { ($0.title, $0) })
                }
                SettingRow(store.history.clips.count == 1 ? "1 saved copy" : "\(store.history.clips.count) saved copies") {
                    Button("Clear…") { if confirm("Clear your clipboard history?", "Clear") { store.clear() } }
                        .disabled(store.history.clips.isEmpty)
                }
            }
        }
        if store.enabled {
            section("Private copies") {
                note("Quickly skips anything a password manager marks as private. You can also pick apps it should never save from.")
                ForEach(store.excluded, id: \.id) { app in
                    HStack(spacing: 9) {
                        if let path = app.path { Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 20, height: 20) }
                        Text(app.name)
                        Spacer()
                        Button("Remove") { store.include(app) }.accessibilityLabel("Remove \(app.name)")
                    }
                }
                Button("Add App…", systemImage: "plus", action: addApps)
            }
            section("Paste into apps") {
                SettingRow("Accessibility") {
                    if canPaste { Label("Allowed", systemImage: "checkmark.circle") }
                    else { Button("Accessibility Settings ↗") { Paster.openAccessibilitySettings() } }
                }
                note(canPaste ? "Quickly pastes what you pick into the app you’re using."
                     : "Until you allow Accessibility access, Quickly copies what you pick and you press ⌘V.")
            }
        }
    }

    private func turn(_ on: Bool) {
        if on || store.history.clips.isEmpty || confirm("Turn off clipboard history?", "Turn Off") { store.setEnabled(on) }
    }

    private func confirm(_ question: String, _ button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "This deletes everything Quickly saved from your clipboard. You can’t undo it."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: button).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier else { continue }
            store.exclude(.init(id: id, name: url.deletingPathExtension().lastPathComponent, path: url.path))
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.instrument(size: 13, weight: .semibold)).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 11, content: content).groupPanel()
        }
    }

    private func note(_ message: String) -> some View {
        Text(message).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
}

import QuicklyKit
import SwiftUI

/// The first page of Settings: everything Quickly can do, in plain words,
/// grouped by what somebody would want done. Each entry has something to
/// click: an example that opens Quickly with it typed, or the place it's set up.
struct GuideSettings: View {
    let launcherCombo: String
    let emojiCombo: String
    let clipboardCombo: String
    /// Opens Quickly with this typed. It never presses Return.
    let type: (String) -> Void
    let openEmoji: () -> Void
    let openClipboard: () -> Void
    let goTo: (SettingsView.Page) -> Void

    private enum Action {
        case type(String)
        case button(String, () -> Void)
    }

    private struct Entry: Identifiable {
        let symbol: String
        let title: String
        let detail: String
        let action: Action
        var id: String { title }
    }

    private var groups: [(title: String, entries: [Entry])] {
        [
            ("Find things", [
                Entry(symbol: "square.grid.2x2", title: "Open apps and System Settings",
                      detail: "Type the first few letters and press Return.", action: .type("saf")),
                Entry(symbol: "folder.fill", title: "Open a folder",
                      detail: "Downloads, Documents, Desktop and the other usual ones open by name.", action: .type("downloads")),
                Entry(symbol: "link", title: "Go to a web address",
                      detail: "Type or paste one and press Return.", action: .type("birchtree.me")),
                Entry(symbol: "text.quote", title: "Paste text you type often",
                      detail: "Save an address, a reply or a signature as a snippet, then paste it by name.", action: .button("Set Up") { goTo(.search) }),
                Entry(symbol: "bookmark", title: "Keep links a few letters away",
                      detail: "Save a page, a folder or an app link as a quicklink and open it by name.", action: .button("Set Up") { goTo(.search) }),
                Entry(symbol: "folder", title: "Find a file",
                      detail: "Start with / and type part of its name.", action: .type("/invoice")),
                web,
                Entry(symbol: "calendar", title: "See your day",
                      detail: "Type today, tomorrow or next meeting. Return joins a call that’s about to start.", action: .type("today")),
                Entry(symbol: "house", title: "Keep favorites on Home",
                      detail: "Pin apps and skills to see them before you type.", action: .button("Set Up") { goTo(.home) })
            ]),
            ("Save some typing", [
                Entry(symbol: "equal.circle", title: "Do math and convert units",
                      detail: "The answer shows as you type. Return copies it.", action: .type("5 km in mi")),
                Entry(symbol: "clock", title: "Check a time or date",
                      detail: "Compare time zones, or count the days to a date.", action: .type("3pm London")),
                Entry(symbol: "dollarsign.arrow.circlepath", title: "Convert money",
                      detail: "Uses daily rates from the European Central Bank. The amount you type stays on this Mac.", action: .type("20 usd in eur")),
                Entry(symbol: "face.smiling", title: "Insert an emoji",
                      detail: "Press \(emojiCombo) in any app, then search.", action: .button("Open Picker", openEmoji)),
                Entry(symbol: "doc.on.clipboard", title: "Paste something you copied earlier",
                      detail: "Press \(clipboardCombo) in any app, then search or pick from the list.",
                      action: ClipboardStore.shared.enabled ? .button("Open History", openClipboard) : .button("Set Up") { goTo(.clipboard) }),
                Entry(symbol: "character.cursor.ibeam", title: "Edit selected text",
                      detail: "Select text in any app, open Quickly and say what to change, like “make this shorter”.",
                      action: .button("Set Up") { goTo(.search) }),
                Entry(symbol: "waveform", title: "Talk instead of typing",
                      detail: "Press ⌘D in Quickly and speak.", action: .button("Set Up") { goTo(.dictation) }),
                Entry(symbol: "keyboard", title: "Give anything a shortcut",
                      detail: "Select an app or skill and press ⌘K to add keys or a short name.", action: .type("notes"))
            ]),
            ("Get jobs done", [
                Entry(symbol: "rectangle.lefthalf.filled", title: "Move windows",
                      detail: "Halves, thirds, quarters, maximize, center, full screen or the next display. Select one and press ⌘K to give it a shortcut.",
                      action: .type("left half")),
                Entry(symbol: "filemenu.and.selection", title: "Use the menus of the app you’re in",
                      detail: "Type a command’s name, like “export pdf”. Start with > to search only the menus.", action: .type(">")),
                Entry(symbol: "switch.2", title: "Control your Mac",
                      detail: "Lock, sleep, restart, volume, music, Wi-Fi, dark mode, the microphone, hidden files, screenshots and more. Select one and press ⌘K to give it a shortcut.",
                      action: .type("volume 30")),
                Entry(symbol: "clock.arrow.circlepath", title: "Get an earlier answer back",
                      detail: "Answers you copy are kept. Press Return on one to copy it again.", action: .type("calc history")),
                Entry(symbol: "macwindow.on.rectangle", title: "Switch to any window",
                      detail: "Lists every app’s open windows. Add a word to narrow it down.", action: .type("windows")),
                Entry(symbol: "square.stack.3d.up", title: "Run an Apple Shortcut",
                      detail: "Type a shortcut’s name and press Return. It runs in the background.",
                      action: .button("Open Shortcuts") { NSWorkspace.shared.open(URL(fileURLWithPath: AppleShortcuts.appPath)) }),
                Entry(symbol: "sparkles", title: "Have Claude make a skill",
                      detail: "Describe a small job. Claude writes a script for it, and you check it before it runs.",
                      action: .type("roll two dice")),
                Entry(symbol: "bolt", title: "Run a skill again",
                      detail: "Saved skills show up when you search. Browse them all here.",
                      action: .button("Open Skills") { SkillsBrowserController.shared.show() }),
                Entry(symbol: "text.badge.checkmark", title: "Give selected text to a skill",
                      detail: "Select text, open Quickly and ask for something like “make a calendar event from this”.",
                      action: .button("Set Up") { goTo(.search) }),
                Entry(symbol: "timer", title: "Make a timer, counter or chart",
                      detail: "Build a small window for it. You don’t need Claude.", action: .button("New Panel") { PanelEditor.show() }),
                Entry(symbol: "terminal", title: "Run a terminal command",
                      detail: "Start with ! and type the command.", action: .type("!uptime")),
                Entry(symbol: "link", title: "Use an online service",
                      detail: "Connect an API so your skills can read from it.", action: .button("Set Up") { goTo(.connections) })
            ]),
            ("Make it yours", [
                Entry(symbol: "paintpalette", title: "Change how it looks",
                      detail: "Pick a theme, or describe one to Claude.", action: .button("Themes") { goTo(.themes) }),
                Entry(symbol: "chart.bar", title: "See what you use",
                      detail: "Monthly and yearly counts, kept on this Mac.", action: .button("Open Usage") { UsageWindowController.shared.show() }),
                Entry(symbol: "stethoscope", title: "Fix a problem",
                      detail: "Check permissions, shortcuts and Claude Code.", action: .button("Check") { HealthWindowController.shared.show() }),
                Entry(symbol: "arrow.down.circle", title: "Stay up to date",
                      detail: Updates.isOn ? "Quickly checks for a new version once a day and asks before installing it."
                                           : "A release copy updates itself. This one is a local build.",
                      action: .type("check for updates"))
            ])
        ]
    }

    /// Uses a keyword that works right now, since these can be changed.
    private var web: Entry {
        if let site = FallbackStore.shared.active.first(where: { $0.kind == .web && !$0.keyword.isEmpty }) {
            return Entry(symbol: "globe", title: "Search the web",
                         detail: "Start with \(site.keyword) to \(site.title.prefix(1).lowercased() + site.title.dropFirst()).",
                         action: .type(site.keyword + " best hiking boots"))
        }
        return Entry(symbol: "globe", title: "Search the web", detail: "Choose the sites Quickly can search.",
                     action: .button("Set Up") { goTo(.search) })
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(launcherCombo).font(.instrument(size: 15, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 7).plate()
            Text("Press this in any app to open Quickly. It all starts there.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Show Welcome") { (NSApp.delegate as? AppDelegate)?.showWelcome() }.fixedSize()
        }
        .groupPanel()
        ForEach(groups, id: \.title) { group in
            VStack(alignment: .leading, spacing: 9) {
                SectionTitle(group.title)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(group.entries) { entry in
                        if entry.id != group.entries.first?.id { Divider() }
                        row(entry)
                    }
                }
                .groupPanel()
            }
        }
    }

    private func row(_ entry: Entry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.symbol).font(.instrument(size: 15)).foregroundStyle(QuicklyStyle.accent).frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).fontWeight(.semibold)
                Text(entry.detail).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            switch entry.action {
            case .type(let text):
                Button { type(text) } label: {
                    HStack(spacing: 6) {
                        Text("Try").foregroundStyle(QuicklyStyle.secondary)
                        Text(text).font(.system(size: 12, weight: .medium, design: .monospaced))
                    }
                }
                .fixedSize()
                .help("Opens Quickly with this typed")
                .accessibilityLabel("Try “\(text)”")
            case .button(let title, let perform):
                Button(title, action: perform).fixedSize().accessibilityLabel("\(title): \(entry.title)")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

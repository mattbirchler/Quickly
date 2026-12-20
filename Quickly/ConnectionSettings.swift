import AppKit
import QuicklyKit
import SwiftUI

struct ConnectionSettings: View {
    @Bindable private var store = Connections.shared
    @State private var adding = false
    @State private var name = ""
    @State private var docs = ""
    @State private var origin = ""
    @State private var topics = ""
    @State private var key = ""
    @State private var auth = APIConnection.Auth.bearer
    @State private var selection: Set<UUID> = []
    @State private var question = ""
    @State private var error = ""
    @State private var status = ""
    @State private var replacing: APIConnection?
    @State private var removing: APIConnection?

    private var selected: [APIConnection] { store.services.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if adding || store.services.isEmpty || replacing != nil {
                editor
            } else {
                BuildSummary(connectedOnly: true)
                composer
                HStack {
                    Text("Your APIs").fontWeight(.semibold)
                    Spacer()
                    Button("Connect API", systemImage: "plus") { clear(); adding = true }
                }
                ForEach(store.services) { service in serviceRow(service) }
            }
            if !error.isEmpty { Label(error, systemImage: "exclamationmark.circle").fixedSize(horizontal: false, vertical: true) }
            if !status.isEmpty { Label(status, systemImage: "checkmark.circle").foregroundStyle(QuicklyStyle.secondary) }
        }
        .onChange(of: store.openID, initial: true) { _, _ in
            question = store.incoming
            let matches = store.matching(question)
            selection = Set((matches.isEmpty ? Array(store.services.prefix(1)) : matches).map(\.id))
            clear()
        }
        .onDisappear { key = "" }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.title == "Quickly Settings" { key = "" }
        }
        .alert("Disconnect \(removing?.name ?? "API")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { service in
            Button("Disconnect", role: .destructive) {
                do { try store.remove(service); selection.remove(service.id); clear() }
                catch { self.error = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This deletes its saved key and read permissions. Skills stay in your library.") }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("Ask or build", systemImage: "sparkles").font(.instrument(size: 15, weight: .semibold))
            hint("Ask for a text answer, or build a reusable panel or Home widget.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(store.services) { service in
                    let active = selection.contains(service.id)
                    Button {
                        if active { selection.remove(service.id) } else { selection.insert(service.id) }
                    } label: {
                        HStack {
                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            Text(service.name).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(ActionStyle(kind: active ? .primary : .secondary))
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            TextField("What were my totals last week?", text: $question, axis: .vertical)
                .lineLimit(2...5).inputStyle().accessibilityLabel("Question or skill description")
            HStack(spacing: 16) {
                hint("Claude gets your prompt and public docs. Keys stay in Keychain.")
                Spacer(minLength: 0)
                Button("Ask", systemImage: "text.bubble") {
                    AnswerWindowController.shared.ask(question.trimmingCharacters(in: .whitespacesAndNewlines), using: selected)
                }.buttonStyle(ActionStyle(kind: .primary))
                    .disabled(selected.isEmpty || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Build Skill", systemImage: "hammer") {
                    SkillCenter.shared.build(question.trimmingCharacters(in: .whitespacesAndNewlines), using: selected)
                    question = ""
                    store.incoming = ""
                    status = ""
                }.disabled(selected.isEmpty || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.groupPanel()
    }

    private func serviceRow(_ service: APIConnection) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "link").font(.instrument(size: 16)).frame(width: 32, height: 32).plate()
            VStack(alignment: .leading, spacing: 2) {
                Text(service.name).fontWeight(.semibold)
                hint(service.origin + "  ·  " + service.auth.rawValue)
                if !service.topics.isEmpty { hint(service.topics) }
            }
            Spacer()
            Menu {
                Button("View Documentation") {
                    if let url = try? APIConnection.https(service.docs) { NSWorkspace.shared.open(url) }
                }
                if service.auth != .none {
                    Button("Replace Key…") { clear(); replacing = service }
                }
                Button("Revoke Read Permissions") { store.revoke(service); status = "Read permissions revoked." }
                Divider()
                Button("Disconnect…", role: .destructive) { removing = service }
            } label: { Image(systemName: "ellipsis").frame(width: 26, height: 20) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Manage " + service.name)
        }.groupPanel()
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(replacing == nil ? "Connect an API" : "Replace key for " + (replacing?.name ?? ""), systemImage: "key")
                .font(.instrument(size: 15, weight: .semibold))
            if let replacing {
                hint(replacing.origin + "  ·  " + replacing.auth.rawValue)
            } else {
                field("Name", "Service name", $name)
                field("Public docs", "https://example.com/docs/api", $docs)
                    .onChange(of: docs) { old, value in
                        if origin.isEmpty || origin == suggestedOrigin(old) { origin = suggestedOrigin(value) }
                    }
                field("API origin", "https://api.example.com", $origin)
                field("Topics", "Optional, comma-separated launcher keywords", $topics)
                HStack {
                    Text("Auth header").frame(width: 86, alignment: .leading)
                    Menu(auth.rawValue) {
                        ForEach(APIConnection.Auth.allCases, id: \.self) { choice in
                            Button(choice.rawValue) { auth = choice }
                        }
                    }.fixedSize()
                    if auth == .bearer { hint("Paste the token without “Bearer”.") }
                }
            }
            if (replacing?.auth ?? auth) != .none {
                HStack {
                    Text("API key").frame(width: 86, alignment: .leading)
                    SecureField("Saved in macOS Keychain", text: $key).inputStyle()
                }
            }
            hint("Check the API origin before saving. Keys go only to that origin. Use the smallest scope you need. Keep keys out of URLs and prompts.")
            HStack {
                Spacer()
                if !store.services.isEmpty { Button("Cancel") { clear() } }
                Button(replacing == nil ? "Connect" : "Save Key") { save() }.buttonStyle(ActionStyle(kind: .primary))
            }
        }.groupPanel()
    }

    private func suggestedOrigin(_ address: String) -> String {
        guard let host = URL(string: address)?.host, host.contains(".") else { return "" }
        return "https://" + host
    }

    private func field(_ label: String, _ prompt: String, _ value: Binding<String>) -> some View {
        HStack {
            Text(label).frame(width: 86, alignment: .leading)
            TextField(prompt, text: value).inputStyle().accessibilityLabel(label)
        }
    }

    private func save() {
        do {
            let service = try replacing ?? APIConnection(name: name, docs: docs.trimmingCharacters(in: .whitespacesAndNewlines),
                                                         origin: origin.trimmingCharacters(in: .whitespacesAndNewlines), auth: auth, topics: topics)
            try store.save(service, key: key)
            selection.insert(service.id)
            clear()
        } catch { self.error = error.localizedDescription }
    }

    private func clear() {
        adding = false
        replacing = nil
        name = ""; docs = ""; origin = ""; topics = ""; key = ""; error = ""; status = ""
        auth = .bearer
    }
}

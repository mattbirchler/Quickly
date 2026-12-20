import AppKit
import QuicklyKit
import SwiftUI

struct ConnectionSettings: View {
    @Bindable private var store = Connections.shared
    private enum Page { case library, access, details, replaceKey, compose }
    @State private var page = Page.library
    @State private var editing: APIConnection?
    @State private var removing: APIConnection?
    @State private var name = ""
    @State private var endpoint = ""
    @State private var docs = ""
    @State private var overview = ""
    @State private var examples = ""
    @State private var topics = ""
    @State private var key = ""
    @State private var auth = APIConnection.Auth.bearer
    @State private var selection: Set<UUID> = []
    @State private var question = ""
    @State private var error = ""
    @State private var status = ""
    @State private var suggestion: Task<Void, Never>?

    private var selected: [APIConnection] { store.services.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch page {
            case .library: library
            case .access, .replaceKey: access
            case .details: details
            case .compose: composer
            }
            if !error.isEmpty {
                Label(error, systemImage: "exclamationmark.circle").fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: store.openID, initial: true) { _, _ in
            let incoming = store.incoming.trimmingCharacters(in: .whitespacesAndNewlines)
            store.incoming = ""
            clear()
            if incoming.hasPrefix("https://") {
                endpoint = incoming
                page = .access
            } else if !incoming.isEmpty, !store.services.isEmpty {
                let matches = store.matching(incoming)
                if !matches.contains(where: { $0.isLabel(incoming) }) {
                    compose(with: matches.isEmpty ? Array(store.services.prefix(1)) : matches, request: incoming)
                }
            }
        }
        .onDisappear { clear() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.title == "Quickly Settings" { clear() }
        }
        .alert("Disconnect \(removing?.name ?? "API")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { service in
            Button("Disconnect", role: .destructive) {
                do { try store.remove(service); clear() }
                catch { self.error = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This deletes its saved key and read permissions. Skills stay in your library.") }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 12) {
            let monitoring = SkillCenter.shared.jobs.contains { $0.connectionIDs?.isEmpty == false && ($0.active || $0.state == .ready) }
            HStack {
                Text("Saved APIs").font(.instrument(size: 15, weight: .semibold))
                Spacer()
                if !monitoring {
                    Button("Activity", systemImage: "waveform.path.ecg") {
                        SkillsBrowserController.shared.showActivity()
                    }.buttonStyle(ActionStyle(kind: .quiet))
                }
                Button("Add API", systemImage: "plus") { clear(); page = .access }
                    .buttonStyle(ActionStyle(kind: .primary))
            }
            if !status.isEmpty {
                Label(status, systemImage: "checkmark.circle").font(.instrument(size: 12, weight: .medium))
            }
            if monitoring { BuildSummary(connectedOnly: true) }
            ForEach(store.services) { service in serviceRow(service) }
        }
    }

    private func serviceRow(_ service: APIConnection) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: "link").font(.instrument(size: 16)).frame(width: 34, height: 34).plate()
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.name).font(.instrument(size: 15, weight: .semibold)).lineLimit(1)
                    Text(verbatim: service.endpoint).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                        .lineLimit(1).truncationMode(.middle).help(service.endpoint).textSelection(.enabled)
                }
                Spacer()
                Button("Use…") { compose(with: [service]) }
                Menu {
                    Button("Edit Details…") { edit(service) }
                    if let url = try? APIConnection.https(service.docs) {
                        Button("View Documentation") { NSWorkspace.shared.open(url) }
                    }
                    if service.auth != .none {
                        Button("Replace Key…") { clear(); editing = service; page = .replaceKey }
                    }
                    Button("Revoke Read Permissions") { store.revoke(service); status = "Read permissions revoked." }
                    Divider()
                    Button("Disconnect…", role: .destructive) { removing = service }
                } label: { Image(systemName: "ellipsis").frame(width: 26, height: 20) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Manage " + service.name)
            }
            if let overview = service.overview {
                Text(verbatim: overview).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let examples = service.examples {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Example uses").font(.instrument(size: 12, weight: .semibold)).foregroundStyle(QuicklyStyle.secondary)
                    ForEach(Array(examples.enumerated()), id: \.offset) { _, example in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Image(systemName: "circle.fill").font(.system(size: 4)).baselineOffset(3)
                            Text(verbatim: example).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                }
            }
            if !service.topics.isEmpty { hint("Topics · " + service.topics) }
            Divider()
            HStack {
                hint(service.auth == .none ? "No authentication" : service.auth.rawValue + " · Keychain")
                Spacer()
                Button(service.overview == nil && service.examples == nil ? "Add description" : "Edit details", systemImage: "pencil") { edit(service) }
                    .buttonStyle(ActionStyle(kind: .quiet))
            }
        }.groupPanel()
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let editing {
                Label("Replace key for " + editing.name, systemImage: "key").font(.instrument(size: 15, weight: .semibold))
                hint(editing.origin + "  ·  " + editing.auth.rawValue)
            } else {
                step(1, title: "Add an endpoint")
                field("Name", "Service name", $name)
                field("Endpoint", "https://api.example.com/v1", $endpoint)
                field("Public docs", "Optional HTTPS link", $docs)
                HStack {
                    Text("Access").frame(width: 86, alignment: .leading)
                    Menu(auth == .none ? "No key" : auth.rawValue) {
                        ForEach(APIConnection.Auth.allCases, id: \.self) { choice in
                            Button(choice == .none ? "No key" : choice.rawValue) { auth = choice }
                        }
                    }.fixedSize()
                    if auth == .bearer { hint("Paste the token without “Bearer”.") }
                }
            }
            if (editing?.auth ?? auth) != .none {
                HStack {
                    Text("API key").frame(width: 86, alignment: .leading)
                    SecureField("Saved in macOS Keychain", text: $key).inputStyle().accessibilityLabel("API key")
                }
            }
            hint("Check the endpoint before saving. Keep credentials out of URLs and descriptions. Saving makes no API requests.")
            HStack {
                if !store.services.isEmpty { Button("Cancel") { clear() } }
                Spacer()
                if let editing {
                    Button("Save Key") {
                        do { try store.save(editing, key: key); clear(); status = "Key updated." }
                        catch { self.error = error.localizedDescription }
                    }.buttonStyle(ActionStyle(kind: .primary))
                } else {
                    Button("Continue", systemImage: "arrow.right") { next() }.buttonStyle(ActionStyle(kind: .primary))
                }
            }
        }.groupPanel()
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let editing {
                Text(editing.name).font(.instrument(size: 15, weight: .semibold))
                hint(editing.endpoint)
                field("Public docs", "Optional HTTPS link", $docs).disabled(suggestion != nil)
            } else {
                step(2, title: "About " + name)
            }
            if !docs.isEmpty && (overview.isEmpty || examples.isEmpty || suggestion != nil) {
                HStack(spacing: 10) {
                    if suggestion != nil {
                        ProgressView().controlSize(.small)
                        Button("Stop") { stopSuggesting() }
                    } else {
                        Button("Suggest from docs", systemImage: "sparkles") { suggest() }
                    }
                    hint("Claude uses the public docs to fill empty fields.")
                }
            }
            Text("What can it do?").fontWeight(.medium)
            TextField("Describe the data and actions it offers…", text: $overview, axis: .vertical)
                .lineLimit(2...4).inputStyle().accessibilityLabel("What the API can do")
            Text("Example uses").fontWeight(.medium)
            TextField("Add one idea per line, like “Compare sales by month”", text: $examples, axis: .vertical)
                .lineLimit(2...5).inputStyle().accessibilityLabel("Example uses, one per line")
            field("Topics", "Optional launcher keywords, separated by commas", $topics)
            HStack {
                Button(editing == nil ? "Back" : "Cancel") {
                    if editing == nil { stopSuggesting(); error = ""; page = .access }
                    else { clear() }
                }
                Spacer()
                Button(editing == nil ? "Save API" : "Save Changes") { save() }.buttonStyle(ActionStyle(kind: .primary))
                    .disabled(suggestion != nil)
            }
        }.groupPanel()
    }

    private func step(_ number: Int, title: String) -> some View {
        HStack {
            Text(title).font(.instrument(size: 15, weight: .semibold)).lineLimit(1)
            Spacer()
            Text("Step \(number) of 2").font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
        }
    }

    private func field(_ label: String, _ prompt: String, _ value: Binding<String>) -> some View {
        HStack {
            Text(label).frame(width: 86, alignment: .leading)
            TextField(prompt, text: value).inputStyle().accessibilityLabel(label)
        }
    }

    private func edit(_ service: APIConnection) {
        clear()
        editing = service
        overview = service.overview ?? ""
        examples = service.examples?.joined(separator: "\n") ?? ""
        topics = service.topics
        docs = service.docs
        page = .details
    }

    private func next() {
        do {
            let service = try APIConnection(name: name, endpoint: endpoint, docs: docs, auth: auth)
            guard !store.services.contains(where: { $0.name.lowercased() == service.name.lowercased() }) else {
                throw APIProblem("That name is already connected.")
            }
            _ = try service.request(path: "/", key: key.trimmingCharacters(in: .whitespacesAndNewlines))
            name = service.name
            docs = service.docs
            error = ""
            page = .details
        } catch { self.error = error.localizedDescription }
    }

    private func save() {
        do {
            let service = try editing ?? APIConnection(name: name, endpoint: endpoint, docs: docs, auth: auth)
            let updated = try service.described(overview: overview, examples: examples, topics: topics, docs: docs)
            let isNew = editing == nil
            if isNew { try store.save(updated, key: key) }
            else { try store.updateDetails(updated) }
            clear()
            status = updated.name + (isNew ? " saved." : " updated.")
        } catch { self.error = error.localizedDescription }
    }

    private func suggest() {
        error = ""
        suggestion = Task {
            defer { if !Task.isCancelled { suggestion = nil } }
            do {
                let ideas = try await Connections.suggestDetails(docs: docs.trimmingCharacters(in: .whitespacesAndNewlines))
                try Task.checkCancellation()
                if overview.isEmpty { overview = String(ideas.overview.prefix(1000)) }
                if examples.isEmpty { examples = ideas.examples.prefix(3).map { String($0.prefix(240)) }.joined(separator: "\n") }
                if overview.isEmpty && examples.isEmpty { error = "No suggestions found. You can describe the API yourself." }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? ClaudeFailure)?.title ?? error.localizedDescription
            }
        }
    }

    private func stopSuggesting() {
        suggestion?.cancel()
        suggestion = nil
    }

    private func clear() {
        stopSuggesting()
        page = store.services.isEmpty ? .access : .library
        editing = nil
        name = ""
        endpoint = ""
        docs = ""
        topics = ""
        key = ""
        error = ""
        status = ""
        overview = ""
        examples = ""
        question = ""
        selection = []
        auth = .bearer
    }

    private func compose(with services: [APIConnection], request: String = "") {
        clear()
        selection = Set(services.map(\.id))
        question = request
        page = .compose
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Button("Back", systemImage: "chevron.left") { clear() }.buttonStyle(ActionStyle(kind: .quiet))
                Text("Use APIs").font(.instrument(size: 15, weight: .semibold))
            }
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
                hint("Claude gets your request, API details and public docs. Keys stay in Keychain.")
                Spacer(minLength: 0)
                Button("Ask", systemImage: "text.bubble") {
                    AnswerWindowController.shared.ask(question.trimmingCharacters(in: .whitespacesAndNewlines), using: selected)
                }.buttonStyle(ActionStyle(kind: .primary))
                    .disabled(selected.isEmpty || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Build Skill", systemImage: "hammer") {
                    SkillCenter.shared.build(question.trimmingCharacters(in: .whitespacesAndNewlines), using: selected)
                    clear()
                }.disabled(selected.isEmpty || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.groupPanel()
    }

}

import AppKit
import Observation
import QuicklyKit
import SwiftUI

@Observable
final class PanelEditor: NSObject, NSWindowDelegate {
    private static var editors: [PanelEditor] = []
    private var window: NSWindow?
    let original: Skill?
    var draft: PanelDraft
    var request: String
    var previous: PanelDraft?
    var applied: PanelDraft?
    var message = ""
    var phase = Dictation.Phase.idle
    private let voice = Dictation()
    private var change: Task<Void, Never>?
    var busy: Bool { change != nil || phase != .idle }
    private var starters: [PanelDraft.Kind: PanelDraft] = [:]
    private let id = "draft-" + UUID().uuidString.lowercased()

    static func show(request: String = "", source: APIConnection? = nil, original: Skill? = nil, temporary: Skill? = nil) {
        let editor = PanelEditor(request: request, original: original, temporary: temporary)
        if let source {
            editor.choose(.metric)
            editor.draft.connection = source.name
            editor.draft.path = String(source.endpoint.dropFirst(source.origin.count))
        }
        editors.append(editor)
        let host = NSHostingController(rootView: PanelEditorView(editor: editor))
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.title = original == nil ? "New Skill" : "Edit Panel"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: 790, height: 640))
        window.minSize = NSSize(width: 730, height: 425)
        window.isReleasedWhenClosed = false
        window.delegate = editor
        editor.window = window
        window.center()
        window.showInFront()
    }

    private init(request: String, original: Skill?, temporary: Skill?) {
        self.original = original
        self.request = request
        var proposed = (original ?? temporary).flatMap(PanelDraft.read) ?? PanelDraft(request: request)
        if original == nil, temporary == nil, proposed.kind == .metric {
            let matches = Connections.shared.matching(request)
            if matches.count == 1 {
                proposed.connection = matches[0].name
                proposed.path = String(matches[0].endpoint.dropFirst(matches[0].origin.count))
            }
        }
        draft = proposed
        super.init()
        voice.onChange = { [weak self] in
            guard let self else { return }
            phase = voice.phase
        }
    }

    func windowWillClose(_ notification: Notification) {
        change?.cancel()
        voice.cancel()
        window = nil
        Self.editors.removeAll { $0 === self }
    }

    func cancel() { window?.close() }

    func choose(_ kind: PanelDraft.Kind) {
        guard draft.kind != kind else { return }
        starters[draft.kind] = draft
        draft = starters[kind] ?? PanelDraft(kind)
        previous = nil
        message = ""
    }

    func dictate() {
        if !voice.active {
            let prefix = request.isEmpty ? "" : request + " "
            voice.onPreview = { [weak self] text in self?.request = prefix + text }
            voice.onText = { [weak self] text in self?.request = prefix + text }
        }
        voice.toggle()
    }

    var service: APIConnection? {
        guard draft.connected else { return nil }
        return Connections.shared.services.first { $0.name == draft.connection }
    }

    var issue: String? {
        if draft.connected, service == nil { return "Choose an available connection." }
        return draft.problem
    }

    func apply() {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !text.isEmpty else { return }
        let before = draft
        let source = service
        message = "Updating preview…"
        change = Task {
            defer { change = nil }
            do {
                let path = try await ClaudeService.shared.locate().get()
                try Task.checkCancellation()
                let reference = try await Connections.reference(for: source.map { [$0] } ?? [])
                try Task.checkCancellation()
                let cli = ClaudeCLI(executable: path, workingDirectory: AppDelegate.supportFolder.appendingPathComponent("claude"))
                let reply = try await cli.run(before.editRequest(text, reference: reference)).get()
                try Task.checkCancellation()
                let updated = try before.applying(reply.decode(PanelDraft.Change.self))
                guard draft == before, source == service else { throw APIProblem("The draft changed. Try again.") }
                guard before != updated else { message = "The draft already matches those settings."; return }
                previous = before
                applied = updated
                draft = updated
                request = ""
                message = "Applied to the preview. Check the settings before saving."
            } catch let failure as ClaudeFailure {
                message = failure.title + ". You can still edit the controls."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func openOnce() {
        guard !busy, issue == nil else { return }
        do {
            let skill = try draft.skill(id: id, folder: SkillCenter.shared.store.folder(for: id))
            let arguments = try skill.manifest.validate([:]).get()
            PanelHost.shared.open(skill, arguments: arguments, temporary: true)
            cancel()
        } catch { message = error.localizedDescription }
    }

    func save() {
        guard !busy, issue == nil else { return }
        do {
            let saved = try SkillCenter.shared.savePanel(draft, replacing: original)
            cancel()
            SkillsBrowserController.shared.show(selecting: saved.id)
        } catch { message = error.localizedDescription }
    }
}

private struct PanelEditorView: View {
    @Bindable var editor: PanelEditor
    @State private var preview: Skill?
    @State private var revision = 0
    private var draft: PanelDraft { editor.draft }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(editor.original == nil ? "New skill" : "Edit panel", systemImage: "rectangle.on.rectangle")
                    .font(.instrument(size: 17, weight: .semibold))
                Spacer()
                ChoiceBar(selection: Binding(get: { draft.kind }, set: editor.choose),
                          items: PanelDraft.Kind.allCases.map { ($0.rawValue.capitalized, $0) })
                    .disabled(editor.busy)
            }.padding(.horizontal, 22).padding(.vertical, 15)
            Divider()
            ScrollView {
                HStack(alignment: .top, spacing: 24) {
                    controls.frame(maxWidth: .infinity).disabled(editor.busy)
                    example.frame(width: 358)
                }.padding(22)
            }
            Divider()
            prompt.padding(.horizontal, 22).padding(.vertical, 14)
            Divider()
            HStack(spacing: 10) {
                Button("Cancel", action: editor.cancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Open Once", action: editor.openOnce)
                    .help("Close to discard. Press ⌘K on the panel to keep a copy.")
                    .disabled(editor.busy || editor.issue != nil)
                Button(editor.original == nil ? "Save Skill" : "Save New Version", action: editor.save)
                    .keyboardShortcut("s").buttonStyle(ActionStyle(kind: .primary))
                    .disabled(editor.busy || editor.issue != nil)
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .quicklyWindow()
        .task(id: draft) {
            if preview != nil { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            var sample = draft
            if sample.kind == .metric {
                // Never present invented values as a live metric.
                if sample.connected { sample.path = "/preview"; sample.field = "" }
                else if sample.numbers.isEmpty { sample.numbers = "4,9,6,8,12,10,15" }
            }
            preview = try? sample.skill(id: "preview", folder: FileManager.default.temporaryDirectory)
            revision += 1
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 5) {
                caption("Panel title")
                TextField("Name your panel", text: $editor.draft.title).inputStyle()
            }
            if draft.kind == .metric { metric }
            HStack {
                Text(draft.kind == .counter ? "Count by" : draft.kind == .metric ? "Days to include" : "Minutes")
                Spacer()
                TextField("Value", text: Binding(get: { draft.amount == 0 ? "" : String(draft.amount) },
                                                   set: { editor.draft.amount = Int($0) ?? 0 }))
                    .multilineTextAlignment(.trailing).inputStyle().frame(width: 74)
                Stepper("Adjust value", value: $editor.draft.amount, in: 1...draft.kind.limit).labelsHidden()
            }
            Toggle("Let me change \(draft.kind.input) on each run", isOn: $editor.draft.adjustable)
                .controlSize(.small)
            if let issue = editor.issue { caption(issue) }
        }
    }

    @ViewBuilder private var metric: some View {
        Picker("Source", selection: Binding(get: { draft.connection }, set: { name in
            editor.draft.connection = name
            editor.draft.path = editor.service.map { String($0.endpoint.dropFirst($0.origin.count)) } ?? ""
            editor.draft.field = ""
        })) {
            Text("Enter numbers").tag("")
            ForEach(Connections.shared.services) { service in Text(service.name).tag(service.name) }
        }
        if draft.connected {
            TextField("GET path, e.g. /stats?days={days}", text: $editor.draft.path).inputStyle()
            TextField("JSON field, e.g. stats.daily", text: $editor.draft.field).inputStyle()
            caption("Use a daily array, oldest first, or a total from a path with {days}. Keep secrets out of the path. Ask Claude below to use the API docs.")
        } else {
            TextField("Daily values, e.g. 4, 9, 6, 8, 12, 10, 15", text: $editor.draft.numbers).inputStyle()
            caption("Oldest first. Numbers are included in the saved skill and exports.")
            Button("Manage API Connections…") { (NSApp.delegate as? AppDelegate)?.showConnections("") }
        }
        Toggle("Show trend", isOn: $editor.draft.trend).controlSize(.small)
    }

    private var example: some View {
        VStack(spacing: 12) {
            caption(draft.kind == .metric && (draft.connected || draft.numbers.isEmpty) ? "Sample preview · No API calls" : "Live preview")
            if let preview {
                let size = PanelSession.size(for: preview.manifest)
                PanelPreview(skill: preview, arguments: [:], revision: revision)
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(QuicklyStyle.line))
                    .shadow(color: .black.opacity(0.09), radius: 6, y: 3)
            } else {
                caption("Complete the settings to preview this panel.").frame(height: 194)
            }
            caption(draft.kind == .metric ? "Save and run to pin this view to Home." : "Open once to try it. Use ⌘K on the panel to save it later.")
            HStack {
                Picker("Accent", selection: $editor.draft.accent) {
                    ForEach(PanelDraft.Accent.allCases, id: \.self) { color in
                        Text(color.rawValue.capitalized).tag(color)
                    }
                }.fixedSize()
                Spacer()
                Toggle("Large panel", isOn: $editor.draft.large).controlSize(.small)
            }.padding(.horizontal, 8).disabled(editor.busy)
            if editor.original != nil { caption("Saving a new version resets trust and widget approvals.") }
        }.multilineTextAlignment(.center)
    }

    private var prompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Describe your panel or a change…", text: $editor.request, axis: .vertical)
                    .lineLimit(1...3).inputStyle().disabled(editor.busy)
                    .onSubmit { editor.apply() }
                Button(action: editor.dictate) {
                    Image(systemName: editor.phase == .idle ? "mic.fill" : "stop.fill")
                }
                .accessibilityLabel(editor.phase == .idle ? "Dictate" : "Stop dictation")
                .keyboardShortcut("d").disabled(editor.busy && editor.phase == .idle)
                Button("Apply with Claude", action: editor.apply).keyboardShortcut(.return, modifiers: .command)
                    .disabled(editor.busy || editor.request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                if editor.phase != .idle { caption(editor.phase == .listening ? "Listening…" : "Preparing dictation…") }
                else { caption(editor.message.isEmpty ? "Claude receives your request and panel settings" + (draft.connected ? " with the selected API reference." : ".") : editor.message) }
                Spacer()
                if let previous = editor.previous, editor.applied == draft {
                    Button("Undo edit") {
                        editor.draft = previous
                        editor.previous = nil
                        editor.message = ""
                    }.buttonStyle(ActionStyle(kind: .quiet)).disabled(editor.busy)
                }
            }
        }
    }
}

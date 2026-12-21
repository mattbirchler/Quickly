import AppKit
import Observation
import QuicklyKit
import SwiftUI
import UniformTypeIdentifiers

/// What the browser shows: the library as it is on disk right now.
@Observable
final class SkillsBrowserModel {
    var skills: [Skill] = []
    var unreadable: [SkillLoadError] = []
    var selection: String?
    var search = ""
    var showsActivity = false
    var activitySelection: String?
    /// Bumped on every change, so rows re-read trust, badges and last-run times.
    var revision = 0

    init() {
        refresh()
        SkillCenter.shared.observe { [weak self] in self?.refresh() }
    }

    func refresh() {
        skills = SkillCenter.shared.skills.sorted { $0.manifest.title.localizedCaseInsensitiveCompare($1.manifest.title) == .orderedAscending }
        unreadable = SkillCenter.shared.unreadable
        if selection == nil || !skills.contains(where: { $0.id == selection }) { selection = skills.first?.id }
        revision += 1
    }

    var shown: [Skill] {
        let words = search.lowercased().split(separator: " ")
        guard !words.isEmpty else { return skills }
        return skills.filter { skill in
            let text = ([skill.manifest.title, skill.manifest.description] + skill.manifest.examples).joined(separator: "\n").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// Builds and runs, newest first.
    struct Activity: Identifiable {
        enum Kind { case job(BuildJob), run(RunRecord) }
        let id: String
        let date: Date
        let title: String
        let status: String
        let symbol: String
        let kind: Kind
    }

    var activity: [Activity] {
        _ = revision
        let center = SkillCenter.shared
        let jobs = center.jobs.map { job -> Activity in
            let symbol = job.kind == .fix ? "wrench.and.screwdriver" : job.kind == .extend ? "plus.rectangle.on.rectangle" : "sparkles"
            return Activity(id: "job-" + job.id, date: job.created, title: job.title ?? job.request, status: job.status, symbol: job.active ? "waveform.path.ecg" : symbol, kind: .job(job))
        }
        let runs = center.history.map { run in
            Activity(id: "run-" + run.id, date: run.started, title: run.summary,
                     status: run.succeeded ? "Ran" : run.code == "cancelled" ? "Cancelled" : "Didn’t work",
                     symbol: run.succeeded ? "checkmark.circle" : run.code == "cancelled" ? "xmark.circle" : "exclamationmark.triangle", kind: .run(run))
        }
        return (jobs + runs).sorted { $0.date > $1.date }
    }

    /// "New", "Edited by you", "Imported", "Broken".
    func badges(for skill: Skill) -> [String] {
        let center = SkillCenter.shared
        var badges: [String] = []
        if center.brokenReasons[skill.id] != nil { badges.append("Broken") }
        if center.isEdited(skill) { badges.append("Edited by you") }
        if center.states[skill.id]?.isImported == true { badges.append("Imported") }
        if center.states[skill.id]?.lastRun == nil, center.brokenReasons[skill.id] == nil { badges.append("New") }
        if center.isTrusted(skill) { badges.append("Trusted") }
        return badges
    }
}

final class SkillsBrowserController: NSObject, NSWindowDelegate {
    static let shared = SkillsBrowserController()
    static let editorKey = "skillEditor"
    private var window: NSWindow?
    private let model = SkillsBrowserModel()
    var savedSkills: [Skill] { model.skills }

    var focusedActions: ActionList? {
        if model.showsActivity {
            guard let item = model.activity.first(where: { $0.id == model.activitySelection }) ?? model.activity.first else { return nil }
            return .activity(item)
        }
        guard let skill = model.shown.first(where: { $0.id == model.selection }) ?? model.shown.first else { return nil }
        return .library(skill)
    }

    var windowNumber: Int { window?.windowNumber ?? 0 }

    func show(selecting id: String? = nil, activity: Bool = false) {
        model.showsActivity = activity
        SkillCenter.shared.reloadSkills()
        model.refresh()
        if let id { model.search = ""; model.selection = id }
        if window == nil {
            let host = NSHostingController(rootView: SkillsBrowserView(model: model, actions: self))
            let window = NSWindow(contentViewController: host)
            window.title = "Skills"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.setContentSize(NSSize(width: 920, height: 640))
            window.minSize = NSSize(width: 730, height: 440)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("SkillsBrowser")
            window.delegate = self
            window.center()
            self.window = window
        }
        window?.showInFront()
    }

    func showActivity(jobID: String? = nil) {
        showActivity(row: (jobID ?? SkillCenter.shared.building.first?.id).map { "job-" + $0 })
    }

    /// Opens Activity on one row, or on the newest. Being here counts as
    /// having seen whatever failed.
    func showActivity(row: String?) {
        SkillCenter.shared.clearTroubles()
        model.activitySelection = row ?? model.activity.first?.id
        show(activity: true)
    }

    // MARK: Actions

    func run(_ skill: Skill) {
        SkillCenter.shared.launch(skill, review: NSEvent.modifierFlags.contains(.option))
    }

    /// Opens the script in the editor chosen in Settings, or whatever app
    /// opens that kind of file.
    func openInEditor(_ skill: Skill, wholeFolder: Bool = false) {
        let target = wholeFolder ? skill.folder : skill.entryURL
        if let path = UserDefaults.standard.string(forKey: Self.editorKey), FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open([target], withApplicationAt: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
        } else if wholeFolder {
            NSWorkspace.shared.open(target)
        } else {
            // A script's default "open" may be to run it in Terminal. TextEdit is the safe fallback.
            let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) ?? URL(fileURLWithPath: "/System/Applications/TextEdit.app")
            NSWorkspace.shared.open([target], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func reveal(_ skill: Skill) {
        NSWorkspace.shared.activateFileViewerSelecting([skill.folder])
    }

    func duplicate(_ skill: Skill) {
        if let copy = SkillCenter.shared.duplicate(skill) { model.selection = copy.id }
    }

    func export(_ skill: Skill) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = skill.id + "." + SkillStore.folderExtension
        panel.message = "The file holds the skill's manifest, script and notes. It doesn't carry trust or run history."
        guard let window else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try SkillCenter.shared.store.export(id: skill.id, to: url)
            } catch {
                ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle.fill", title: "Couldn’t export the skill",
                                              message: error.localizedDescription.firstLine, duration: 10))
            }
        }
    }

    func importSkill() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a .quicklyskill file or a skill folder."
        guard let window else { return }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { ReviewWindowController.shared.show(importing: url) }
        }
    }

    @discardableResult
    func restore(_ skill: Skill, version: Int) -> Bool {
        let folder = skill.folder.appendingPathComponent("versions/\(version)")
        let center = SkillCenter.shared
        guard case .success(let old) = SkillStore.read(folder), old.id == skill.id,
              center.store.skill(id: skill.id) == skill, (try? center.store.save(old)) != nil else {
            ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle", title: "Couldn’t restore this version",
                                          message: "Check that the saved skill and its archive are still available."))
            return false
        }
        center.reloadSkills()
        model.refresh()
        return true
    }

    func versions(of skill: Skill) -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: skill.folder.appendingPathComponent("versions").path)) ?? []
        return names.compactMap(Int.init).sorted(by: >)
    }
}

private struct SkillsBrowserView: View {
    @Bindable var model: SkillsBrowserModel
    let actions: SkillsBrowserController

    @FocusState private var searching: Bool

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    ChoiceBar(selection: $model.showsActivity, items: [("Skills", false), ("Activity", true)])
                    Spacer()
                    Button { actions.importSkill() } label: { Image(systemName: "square.and.arrow.down") }
                        .buttonStyle(ActionStyle(kind: .quiet))
                        .help("Import a skill").accessibilityLabel("Import a skill")
                }
                .padding(.horizontal, 14)
                if !model.showsActivity {
                    Button { PanelEditor.show() } label: {
                        Label("New Skill", systemImage: "plus").frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut("n").padding(.horizontal, 14)
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(QuicklyStyle.secondary)
                        TextField("Search skills", text: $model.search).textFieldStyle(.plain).focused($searching)
                            .onKeyPress(.downArrow) { moveSelection(by: 1); return .handled }
                            .onKeyPress(.upArrow) { moveSelection(by: -1); return .handled }
                        if !model.search.isEmpty {
                            Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).accessibilityLabel("Clear search")
                        }
                    }
                    .padding(8).plate().padding(.horizontal, 14)
                }
                rows
                Divider()
                Text(model.showsActivity ? (model.activity.count == 1 ? "1 activity" : "\(model.activity.count) builds and runs") : "\(model.shown.count) of \(model.skills.count) skills")
                    .font(.instrument(size: 11, weight: .medium)).foregroundStyle(QuicklyStyle.secondary)
                    .padding(.horizontal, 18).padding(.bottom, 14)
            }
            .padding(.top, 12)
            .frame(minWidth: 230, idealWidth: 270, maxWidth: 300)
            .background(QuicklyStyle.subtle.ignoresSafeArea())
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in ReviewWindowController.shared.show(importing: url) }
                }
                return true
            }
            detail.frame(minWidth: 474, maxWidth: .infinity, maxHeight: .infinity)
        }
        .quicklyWindow()
        .background {
            Button("Find") { model.showsActivity = false; searching = true }
                .keyboardShortcut("f").hidden()
        }
    }

    private var selectedID: String? {
        if model.showsActivity {
            return model.activity.first { $0.id == model.activitySelection }?.id ?? model.activity.first?.id
        }
        return model.shown.first { $0.id == model.selection }?.id ?? model.shown.first?.id
    }

    private func select(_ id: String) {
        if model.showsActivity { model.activitySelection = id } else { model.selection = id }
    }

    private func moveSelection(by delta: Int) {
        let ids = model.showsActivity ? model.activity.map(\.id) : model.shown.map(\.id)
        guard let id = selectedID, let index = ids.firstIndex(of: id) else { return }
        let next = index + delta
        if ids.indices.contains(next) { select(ids[next]) }
    }

    private var rows: some View {
        let current = selectedID
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if model.showsActivity {
                        ForEach(model.activity) { item in
                            row(item.id, selected: item.id == current, symbol: item.symbol) {
                                Text(item.title).font(.instrument(size: 13, weight: .medium)).lineLimit(1)
                                Text(item.status + "  ·  " + item.date.formatted(.relative(presentation: .named)))
                                    .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary).lineLimit(1)
                            }
                        }
                    } else {
                        ForEach(model.shown, id: \.id) { skill in
                            row(skill.id, selected: skill.id == current, symbol: skill.manifest.isPanel ? "macwindow" : "terminal") {
                                SkillRow(skill: skill, badges: model.badges(for: skill))
                            }
                        }
                        if model.search.isEmpty, !MissStore.shared.log.entries.isEmpty { misses }
                        ForEach(model.unreadable, id: \.folder) { broken in
                            VStack(alignment: .leading, spacing: 4) {
                                Label(broken.folder.lastPathComponent, systemImage: "exclamationmark.triangle")
                                Text(broken.message).font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
                            }.groupPanel()
                        }
                    }
                }.padding(.horizontal, 10)
            }
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                guard direction == .down || direction == .up else { return }
                moveSelection(by: direction == .down ? 1 : -1)
            }
            .onChange(of: selectedID) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    /// Searches that found nothing: the list of what Quickly could learn next.
    @ViewBuilder private var misses: some View {
        HStack {
            Text("Things you looked for").font(.instrument(size: 11, weight: .semibold)).foregroundStyle(QuicklyStyle.secondary)
            Spacer()
            Button("Clear") { MissStore.shared.clear() }.buttonStyle(ActionStyle(kind: .quiet)).font(.instrument(size: 11))
        }
        .padding(.horizontal, 8).padding(.top, 14)
        ForEach(MissStore.shared.log.entries.prefix(8)) { miss in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(miss.text).font(.instrument(size: 13, weight: .medium)).lineLimit(1)
                    Text((miss.count == 1 ? "Once" : "\(miss.count) times") + "  ·  " + miss.last.formatted(.relative(presentation: .named)))
                        .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("Build") {
                    MissStore.shared.remove(miss.id)
                    let job = SkillCenter.shared.build(miss.text)
                    actions.showActivity(jobID: job.id)
                }
                .help("Ask Claude to build a skill for “\(miss.text)”")
                Button { MissStore.shared.remove(miss.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(ActionStyle(kind: .quiet)).accessibilityLabel("Forget \(miss.text)")
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .accessibilityElement(children: .contain)
        }
    }

    private func row<Content: View>(_ id: String, selected: Bool, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        return Button { select(id) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.instrument(size: 14)).frame(width: 30, height: 30).plate()
                VStack(alignment: .leading, spacing: 3, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.contentShape(Rectangle())
        }
        .buttonStyle(ActionStyle(kind: .row))
        .background(QuicklyStyle.selection.opacity(selected ? 1 : 0), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(id)
    }

    @ViewBuilder private var detail: some View {
        let current = selectedID
        if model.showsActivity {
            if let item = model.activity.first(where: { $0.id == current }) {
                ActivityDetail(item: item, actions: actions).id(item.id)
            } else {
                PageHeading(symbol: "clock", title: "No activity yet", subtitle: "Builds and runs appear here.").padding(40)
            }
        } else if let skill = model.shown.first(where: { $0.id == current }) {
            SkillDetail(skill: skill, model: model, actions: actions)
                .id(skill.id + String(model.revision))
        } else if !model.search.isEmpty {
            PageHeading(symbol: "magnifyingglass", title: "No matching skills", subtitle: "Try a different name or example.").padding(40)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                PageHeading(symbol: "bolt", title: "No skills yet", subtitle: "Choose New Skill to make a panel, or describe a custom skill in the launcher.")
                Button("Import Skill…") { actions.importSkill() }
            }.padding(40)
        }
    }
}

/// One build or one run, in full.
private struct ActivityDetail: View {
    let item: SkillsBrowserModel.Activity
    let actions: SkillsBrowserController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch item.kind {
                case .job(let job): jobBody(job)
                case .run(let run):
                    PageHeading(symbol: item.symbol, title: item.title,
                                subtitle: item.status + "  ·  " + item.date.formatted(date: .abbreviated, time: .shortened))
                    runBody(run)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.instrument(size: 12, weight: .semibold)).foregroundStyle(QuicklyStyle.secondary)
            Text(value).font(.instrument(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }.groupPanel()
    }

    private func code(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .plate()
    }

    @ViewBuilder
    private func jobBody(_ job: BuildJob) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                .font(.instrument(size: 12, weight: .medium)).foregroundStyle(QuicklyStyle.secondary)
            Text(item.title).font(.instrument(size: 21, weight: .semibold))
                .lineLimit(3).help(item.title).accessibilityAddTraits(.isHeader)
        }
        HStack(spacing: 12) {
            BuildIndicator(job: job)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.status).font(.instrument(size: 14, weight: .semibold)).lineLimit(2)
                if job.active {
                    HStack(spacing: 5) {
                        Text("Elapsed")
                        BuildElapsed(job: job)
                    }.font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                }
            }
            Spacer()
            if job.state == .ready {
                Button("Review", systemImage: "arrow.up.right") { SkillCenter.shared.review(job.id) }
                    .buttonStyle(ActionStyle(kind: .primary))
            }
            if job.active || job.state == .asking {
                Button("Cancel Build", role: .destructive) { SkillCenter.shared.cancelBuild(job.id) }
            }
        }.groupPanel()
        if job.state == .asking, let question = job.question { BuildQuestionCard(job: job, question: question) }
        if let sketch = job.sketch, job.active || job.state == .asking { BuildSketchCard(sketch: sketch) }
        if let failure = job.failure, !failure.isEmpty { fact("What went wrong", failure) }
        BuildLivePreview(job: job)
        BuildTimeline(job: job)
        if let asks = job.asks, !asks.isEmpty {
            BuildThread(request: job.request, asks: asks).groupPanel()
        } else if job.title != nil || job.request.count > 120 { fact("You asked for", job.request) }
        if let notes = job.report?.notes, !notes.isEmpty { fact("Claude’s notes", notes) }
        if let proof = job.proof {
            fact("Trial run in a sandbox", (proof.succeeded ? "It ran and said: " : "It reported a problem, which may be the sandbox’s doing: ")
                 + (proof.message.isEmpty ? "nothing" : proof.message))
        }
        if job.costUSD > 0 { let cost = job.costUSD; fact("Usage", cost.formatted(.currency(code: "USD").precision(.fractionLength(2)))) }
        if !job.denials.isEmpty {
            fact("Refused during the build", "Claude asked for these and Quickly said no.")
            code(job.denials.map { $0.tool + ": " + $0.what.firstLine.shortened(to: 110) }.joined(separator: "\n"))
        }
        Button("Show Transcript in Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([SkillCenter.shared.folder(for: job).appendingPathComponent("transcript.jsonl")])
        }
    }

    @ViewBuilder
    private func runBody(_ run: RunRecord) -> some View {
        if !run.message.isEmpty { fact("Result", run.message) }
        fact("Took", Duration.seconds(run.seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
             + (run.startedByItself == true ? "  ·  Started by itself (trusted)" : ""))
        if !run.arguments.isEmpty {
            fact("With", run.arguments.keys.sorted().map { "\($0): \(run.arguments[$0]?.text ?? "")" }.joined(separator: ", "))
        }
        if let detail = run.detail, !detail.isEmpty { code(detail) }
        if !run.logTail.isEmpty {
            Text("What it printed").font(.instrument(size: 12, weight: .semibold)).foregroundStyle(QuicklyStyle.secondary)
            code(run.logTail.suffix(40).joined(separator: "\n"))
        }
        if let skill = SkillCenter.shared.skills.first(where: { $0.id == run.skillID }) {
            Button("Run Again…") { ReviewWindowController.shared.show(skill: skill, arguments: run.arguments) }
        }
    }
}

private struct SkillRow: View {
    let skill: Skill
    let badges: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(skill.manifest.title)
                    .font(.instrument(size: 13, weight: .medium))
                    .lineLimit(1)
                if let combo = ItemShortcuts.shared.assignments[skill.id] {
                    Spacer(minLength: 0)
                    Text(combo.display).font(.instrument(size: 11, weight: .medium))
                        .foregroundStyle(QuicklyStyle.secondary).fixedSize()
                }
            }
            HStack(spacing: 4) {
                ForEach(badges, id: \.self) { badge in
                    Text(badge)
                        .font(.instrument(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(QuicklyStyle.ink.opacity(0.09), in: Capsule())
                }
                if let last = SkillCenter.shared.states[skill.id]?.lastRun {
                    Text("Ran " + last.formatted(.relative(presentation: .named)))
                        .font(.instrument(size: 11))
                        .foregroundStyle(QuicklyStyle.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct SkillDetail: View {
    let skill: Skill
    let model: SkillsBrowserModel
    let actions: SkillsBrowserController
    @State private var confirmingDeletion = false
    @State private var newExample = ""
    @State private var shortcutError: String?

    private var manifest: SkillManifest { skill.manifest }
    private var risk: RiskReport { SkillValidator.scan(skill) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let problem = SkillCenter.shared.brokenReasons[skill.id] { broken(problem) }
                buttons
                shortcut.groupPanel()
                if !manifest.parameters.isEmpty { parameters.groupPanel() }
                examples.groupPanel()
                facts.groupPanel()
                source
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $confirmingDeletion) {
            VStack(alignment: .leading, spacing: 22) {
                PageHeading(symbol: "trash", title: "Move “\(skill.manifest.title)” to the Trash?",
                            subtitle: "You can restore the skill from the Trash.")
                HStack {
                    Spacer()
                    Button("Cancel") { confirmingDeletion = false }.keyboardShortcut(.cancelAction)
                    Button("Move to Trash", role: .destructive) {
                        confirmingDeletion = false
                        SkillCenter.shared.delete(skill)
                    }
                }
            }
            .padding(24).frame(width: 420).quicklyWindow()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            PageHeading(symbol: manifest.isPanel ? "macwindow" : "terminal", title: manifest.title, subtitle: manifest.description,
                        artwork: VeilArt(title: manifest.title))
            Text("Version \(manifest.version)  ·  \(manifest.id)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(QuicklyStyle.secondary)
                .padding(.leading, 57)
        }
    }

    private func broken(_ problem: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("This skill won’t run until its script is fixed.", systemImage: "exclamationmark.triangle.fill")
                .font(.instrument(size: 13, weight: .medium))
            Text(problem).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .plate(radius: 10)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(QuicklyStyle.secondary))
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("Run", systemImage: "play.fill") { actions.run(skill) }
                .help("Option-click to review the inputs before running.")
                .buttonStyle(ActionStyle(kind: .primary))
                .disabled(SkillCenter.shared.brokenReasons[skill.id] != nil)
            if PanelDraft.read(skill) != nil {
                Button("Edit Panel", systemImage: "slider.horizontal.3") { PanelEditor.show(original: skill) }
            } else {
                Button("Customize", systemImage: "slider.horizontal.3") { ReviewWindowController.shared.show(skill: skill, customize: true) }
            }
            let key = "skill:" + skill.id
            let pinned = HomeStore.shared.layout.pins.contains(key)
            Button { HomeStore.shared.hidden.remove(key); HomeStore.shared.layout.togglePin(key) } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
            }
            .help(pinned ? "Unpin from Default Home" : "Pin to Default Home")
            .accessibilityLabel(pinned ? "Unpin from Default Home" : "Pin to Default Home")
            Menu {
                Button("Open in Editor") { actions.openInEditor(skill) }
                Button("Open the Folder in Editor") { actions.openInEditor(skill, wholeFolder: true) }
                Button("Reveal in Finder") { actions.reveal(skill) }
                Divider()
                Button("Duplicate") { actions.duplicate(skill) }
                Button("Export…") { actions.export(skill) }
                Divider()
                Button("Move to Trash", role: .destructive) { confirmingDeletion = true }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).menuIndicator(.hidden).accessibilityLabel("More")
            .fixedSize()
            Spacer()
            if manifest.requestsContext {
                Label("Always review", systemImage: "hand.raised").font(.instrument(size: 11))
            } else {
                Toggle("Trusted", isOn: Binding(get: { SkillCenter.shared.isTrusted(skill) }, set: { SkillCenter.shared.setTrusted($0, skill) }))
                    .controlSize(.small)
                    .help("A trusted skill can run immediately. Changes to the skill reset trust.")
            }
        }
    }

    private var shortcut: some View {
        let shortcuts = ItemShortcuts.shared
        let combo = shortcuts.assignments[skill.id]
        let note = shortcutError ?? (shortcuts.unavailable.contains(skill.id) ? "Shortcut unavailable. Record a different combination." : nil)
        return HStack(spacing: 10) {
            Image(systemName: "keyboard").foregroundStyle(QuicklyStyle.secondary)
            VStack(alignment: .leading, spacing: 4) {
                heading("Global shortcut")
                Text(note ?? shortcutHint)
                    .font(.instrument(size: 12, weight: note == nil ? .regular : .medium))
                    .foregroundStyle(note == nil ? QuicklyStyle.secondary : QuicklyStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            ShortcutRecorder(combo: combo) { new in
                shortcutError = shortcuts.assign(new, to: skill.id)
            }
            if combo != nil {
                Button {
                    shortcutError = shortcuts.clear(skill.id) ? nil : "Couldn’t remove the shortcut."
                } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(QuicklyStyle.secondary)
                .accessibilityLabel("Remove shortcut").help("Remove shortcut")
            }
        }
    }

    private var shortcutHint: String {
        let center = SkillCenter.shared
        guard center.brokenReasons[skill.id] == nil else { return "Fix the script before running it." }
        if center.trustedArguments(for: skill, arguments: [:], confidence: 1, direct: true) != nil {
            return "Runs immediately from any app."
        }
        return "Opens the review card from any app."
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.instrument(size: 13, weight: .semibold)).padding(.bottom, 4)
    }

    private var parameters: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Parameters")
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                ForEach(manifest.parameters, id: \.name) { parameter in
                    GridRow {
                        Text(parameter.displayLabel).font(.instrument(size: 13, weight: .medium))
                        Text(describe(parameter)).font(.instrument(size: 13)).foregroundStyle(QuicklyStyle.secondary)
                    }
                }
            }
        }
    }

    private func describe(_ parameter: SkillParameter) -> String {
        var parts: [String] = []
        switch parameter.type {
        case .choice: parts.append((parameter.values ?? []).joined(separator: ", "))
        case .integer: parts.append("Whole number")
        case .number: parts.append("Number")
        case .boolean: parts.append("Yes or no")
        case .duration: parts.append("Length of time")
        case .file: parts.append("File")
        case .folder: parts.append("Folder")
        case .app: parts.append("App")
        case .string: parts.append("Text")
        }
        if let min = parameter.min, let max = parameter.max { parts.append("\(SkillValue.number(min).text) to \(SkillValue.number(max).text)") }
        if let value = parameter.default { parts.append("default \(parameter.describe(value))") }
        if let source = parameter.context { parts.append(source.title) }
        if let control = parameter.control { parts.append(control.rawValue) }
        if parameter.remember == true { parts.append("remembers last value") }
        if parameter.required == true { parts.append("needed") }
        return parts.joined(separator: "  ·  ")
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Requests that lead here")
            ForEach(manifest.examples, id: \.self) { example in
                HStack(spacing: 6) {
                    Image(systemName: "text.quote").foregroundStyle(QuicklyStyle.secondary).accessibilityHidden(true)
                    Text(example).font(.instrument(size: 13))
                    Spacer()
                    Button {
                        SkillCenter.shared.setExamples(manifest.examples.filter { $0 != example }, for: skill)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .disabled(manifest.examples.count <= 1)
                    .accessibilityLabel("Remove the example \(example)")
                }
            }
            HStack(spacing: 6) {
                TextField("Add another way to ask for this", text: $newExample)
                    .inputStyle()
                    .onSubmit(addExample)
                Button("Add", action: addExample)
                    .disabled(newExample.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func addExample() {
        let text = newExample.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !manifest.examples.contains(text) else { return }
        newExample = ""
        SkillCenter.shared.setExamples(manifest.examples + [text], for: skill)
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Risk and permissions")
            Text((risk.level == .high ? "High risk" : risk.level == .medium ? "Medium risk" : "Low risk")
                 + (risk.reasons.isEmpty ? "" : ": " + risk.reasons.joined(separator: ". ") + "."))
                .font(.instrument(size: 13))
            if !manifest.permissions.isEmpty {
                Text("macOS may ask you to allow: " + manifest.permissions.joined(separator: ", "))
                    .font(.instrument(size: 13))
                    .foregroundStyle(QuicklyStyle.secondary)
            }
            let story = SkillCenter.shared.story(of: skill)
            if story.count > 1 || story.first?.asks.isEmpty == false {
                heading("What you asked for").padding(.top, 10)
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(story) { note in
                        HStack(alignment: .top, spacing: 10) {
                            Text("Version \(note.version)").font(.instrument(size: 12, weight: .semibold))
                                .foregroundStyle(note.isCurrent ? Color.primary : QuicklyStyle.secondary)
                                .frame(width: 66, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                if note.asks.isEmpty {
                                    Text(note.isCurrent ? "Current version" : "Saved earlier").foregroundStyle(QuicklyStyle.secondary)
                                }
                                ForEach(Array(note.asks.enumerated()), id: \.offset) { _, ask in
                                    Text(verbatim: "“" + ask + "”").fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                            }
                            .font(.instrument(size: 13))
                            Spacer(minLength: 6)
                            if !note.isCurrent {
                                Button("Restore") { actions.restore(skill, version: note.version) }.controlSize(.small)
                                    .accessibilityLabel("Restore version \(note.version)")
                            }
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading(manifest.entry)
            Text(ScriptColors.attributed(skill.script.trimmingCharacters(in: .newlines)))
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .plate()
        }
    }
}

/// Use contrast and weight to distinguish shell syntax in both appearances.
enum ScriptColors {
    static func attributed(_ script: String) -> AttributedString {
        var result = AttributedString()
        for (index, line) in script.components(separatedBy: "\n").enumerated() {
            if index > 0 { result += AttributedString("\n") }
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.hasPrefix("#") || trimmed.hasPrefix("--") {
                var comment = AttributedString(line)
                comment.foregroundColor = QuicklyStyle.secondary
                comment.inlinePresentationIntent = .emphasized
                result += comment
                continue
            }
            var piece = AttributedString(line)
            color(&piece, in: line, pattern: #""[^"\n]*"|'[^'\n]*'"#, with: QuicklyStyle.secondary)
            color(&piece, in: line, pattern: #"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"#, with: QuicklyStyle.accent, bold: true)
            result += piece
        }
        return result
    }

    private static func color(_ piece: inout AttributedString, in line: String, pattern: String, with color: Color, bold: Bool = false) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
            guard let range = Range(match.range, in: line),
                  let lower = AttributedString.Index(range.lowerBound, within: piece),
                  let upper = AttributedString.Index(range.upperBound, within: piece) else { continue }
            piece[lower..<upper].foregroundColor = color
            if bold { piece[lower..<upper].inlinePresentationIntent = .stronglyEmphasized }
        }
    }
}

extension NSWindow {
    /// Brings a regular window in front of every app. Quickly is a menu bar
    /// agent and usually isn't the active app when it opens one (the
    /// launcher never activates it), so a plain request to come forward can
    /// be turned down and leave the window behind whatever is in front.
    func showInFront() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}

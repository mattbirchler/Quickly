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
            let status: String = switch job.state {
            case .queued: "Next in line"
            case .building: job.progress.isEmpty ? "Building" : job.progress
            case .ready: "Waiting for you"
            case .failed: "Couldn’t build"
            case .cancelled: "Cancelled"
            case .saved: "Saved"
            case .discarded: "Discarded"
            }
            let symbol = job.kind == .fix ? "wrench.and.screwdriver" : job.kind == .extend ? "plus.rectangle.on.rectangle" : "sparkles"
            return Activity(id: "job-" + job.id, date: job.created, title: job.title ?? job.request, status: status, symbol: symbol, kind: .job(job))
        }
        let runs = center.history.map { run in
            Activity(id: "run-" + run.id, date: run.started, title: run.summary,
                     status: run.succeeded ? "Ran" : run.code == "cancelled" ? "Cancelled" : "Didn’t work",
                     symbol: run.succeeded ? "checkmark.circle" : run.code == "cancelled" ? "xmark.circle" : "exclamationmark.triangle", kind: .run(run))
        }
        return (jobs + runs).sorted { $0.date > $1.date }
    }

    var selected: Skill? {
        skills.first { $0.id == selection }
    }

    /// "New", "Edited by you", "Imported", "Broken".
    func badges(for skill: Skill) -> [(text: String, color: Color)] {
        let center = SkillCenter.shared
        var badges: [(String, Color)] = []
        if center.brokenReasons[skill.id] != nil { badges.append(("Broken", .red)) }
        if center.isEdited(skill) { badges.append(("Edited by you", .blue)) }
        if center.states[skill.id]?.isImported == true { badges.append(("Imported", .purple)) }
        if center.states[skill.id]?.lastRun == nil, center.brokenReasons[skill.id] == nil { badges.append(("New", .green)) }
        if center.isTrusted(skill) { badges.append(("Trusted", .orange)) }
        return badges
    }
}

final class SkillsBrowserController: NSObject, NSWindowDelegate {
    static let shared = SkillsBrowserController()
    static let editorKey = "skillEditor"
    private var window: NSWindow?
    private let model = SkillsBrowserModel()

    var windowNumber: Int { window?.windowNumber ?? 0 }

    func show(selecting id: String? = nil) {
        SkillCenter.shared.reloadSkills()
        model.refresh()
        if let id { model.selection = id }
        if window == nil {
            let host = NSHostingController(rootView: SkillsBrowserView(model: model, actions: self))
            let window = NSWindow(contentViewController: host)
            window.title = "Skills"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.setContentSize(NSSize(width: 880, height: 600))
            window.minSize = NSSize(width: 700, height: 420)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("SkillsBrowser")
            window.delegate = self
            window.center()
            self.window = window
        }
        window?.showInFront()
    }

    func showActivity() {
        model.showsActivity = true
        show()
    }

    // MARK: Actions

    func run(_ skill: Skill) {
        ReviewWindowController.shared.show(skill: skill)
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

    func delete(_ skill: Skill) {
        let alert = NSAlert()
        alert.messageText = "Move “\(skill.manifest.title)” to the Trash?"
        alert.informativeText = "You can put it back from the Trash."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard let window, alert.buttons.first != nil else { return }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { SkillCenter.shared.delete(skill) }
        }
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

    func restore(_ skill: Skill, version: Int) {
        let folder = skill.folder.appendingPathComponent("versions/\(version)")
        guard case .success(var old) = SkillStore.read(folder) else { return }
        old.folder = folder
        _ = try? SkillCenter.shared.store.save(old)
        SkillCenter.shared.reloadSkills()
        model.refresh()
    }

    func versions(of skill: Skill) -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: skill.folder.appendingPathComponent("versions").path)) ?? []
        return names.compactMap(Int.init).sorted(by: >)
    }
}

private struct SkillsBrowserView: View {
    @Bindable var model: SkillsBrowserModel
    let actions: SkillsBrowserController

    var body: some View {
        NavigationSplitView {
            Picker("Show", selection: $model.showsActivity) {
                Text("Skills").tag(false)
                Text("Activity").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.top, 4)
            if model.showsActivity {
                List(model.activity, selection: $model.activitySelection) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.symbol).foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(item.status + "  ·  " + item.date.formatted(.relative(presentation: .named)))
                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(item.id)
                }
                .navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 360)
            } else {
            List(selection: $model.selection) {
                ForEach(model.shown, id: \.id) { skill in
                    SkillRow(skill: skill, badges: model.badges(for: skill))
                        .tag(skill.id)
                }
                if !model.unreadable.isEmpty {
                    Section("Can’t be read") {
                        ForEach(model.unreadable, id: \.folder) { broken in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(broken.folder.lastPathComponent).font(.system(size: 13, weight: .medium))
                                Text(broken.message).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }
                    }
                }
            }
            .searchable(text: $model.search, placement: .sidebar, prompt: "Search skills")
            .navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 360)
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in ReviewWindowController.shared.show(importing: url) }
                }
                return true
            }
            }
        } detail: {
            if model.showsActivity {
                if let item = model.activity.first(where: { $0.id == model.activitySelection }) ?? model.activity.first {
                    ActivityDetail(item: item, actions: actions).id(item.id + String(model.revision))
                } else {
                    ContentUnavailableView("Nothing yet", systemImage: "clock", description: Text("Builds and runs show up here."))
                }
            } else if let skill = model.selected {
                SkillDetail(skill: skill, model: model, actions: actions)
                    .id(skill.id + String(model.revision))
            } else {
                ContentUnavailableView("No skills yet", systemImage: "bolt",
                                       description: Text("Type what you want in Quickly and choose Ask Claude. What it builds is saved here."))
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Import…", systemImage: "square.and.arrow.down") { actions.importSkill() }
                    .help("Add a skill someone shared")
            }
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
                Text(item.title).font(.system(size: 22, weight: .semibold))
                Text(item.status + "  ·  " + item.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                switch item.kind {
                case .job(let job): jobBody(job)
                case .run(let run): runBody(run)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func code(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func jobBody(_ job: BuildJob) -> some View {
        fact("You asked for", job.request)
        if let notes = job.report?.notes, !notes.isEmpty { fact("Claude’s notes", notes) }
        if let failure = job.failure, !failure.isEmpty { fact("What went wrong", failure) }
        if job.costUSD > 0 { let cost = job.costUSD; fact("Usage", cost.formatted(.currency(code: "USD").precision(.fractionLength(2)))) }
        if !job.denials.isEmpty {
            fact("Refused during the build", "Claude asked for these and Quickly said no.")
            code(job.denials.map { $0.tool + ": " + $0.what.firstLine.shortened(to: 110) }.joined(separator: "\n"))
        }
        HStack {
            if job.state == .ready { Button("Review") { SkillCenter.shared.review(job.id) }.buttonStyle(.borderedProminent) }
            if job.state == .building || job.state == .queued { Button("Cancel") { SkillCenter.shared.cancelBuild(job.id) } }
            Button("Show the Transcript") {
                NSWorkspace.shared.activateFileViewerSelecting([SkillCenter.shared.folder(for: job).appendingPathComponent("transcript.jsonl")])
            }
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
            Text("What it printed").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            code(run.logTail.suffix(40).joined(separator: "\n"))
        }
        if let skill = SkillCenter.shared.skills.first(where: { $0.id == run.skillID }) {
            Button("Run Again…") { ReviewWindowController.shared.show(skill: skill, arguments: run.arguments) }
        }
    }
}

private struct SkillRow: View {
    let skill: Skill
    let badges: [(text: String, color: Color)]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(skill.manifest.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            HStack(spacing: 4) {
                ForEach(badges, id: \.text) { badge in
                    Text(badge.text)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(badge.color.opacity(0.18), in: Capsule())
                }
                if let last = SkillCenter.shared.states[skill.id]?.lastRun {
                    Text("Ran " + last.formatted(.relative(presentation: .named)))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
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
    @State private var newExample = ""

    private var manifest: SkillManifest { skill.manifest }
    private var risk: RiskReport { SkillValidator.scan(skill) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let problem = SkillCenter.shared.brokenReasons[skill.id] { broken(problem) }
                buttons
                if !manifest.parameters.isEmpty { parameters }
                examples
                facts
                source
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(manifest.title).font(.system(size: 24, weight: .semibold))
            Text(manifest.description).font(.system(size: 14)).foregroundStyle(.secondary)
            Text("Version \(manifest.version)  ·  \(manifest.id)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
    }

    private func broken(_ problem: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("This skill won’t run until its script is fixed.", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .medium))
            Text(problem).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("Run…") { actions.run(skill) }
                .buttonStyle(.borderedProminent)
                .disabled(SkillCenter.shared.brokenReasons[skill.id] != nil)
            Button("Open in Editor") { actions.openInEditor(skill) }
            Menu("More") {
                Button("Open the Folder in Editor") { actions.openInEditor(skill, wholeFolder: true) }
                Button("Reveal in Finder") { actions.reveal(skill) }
                Divider()
                Button("Duplicate") { actions.duplicate(skill) }
                Button("Export…") { actions.export(skill) }
                Divider()
                Button("Move to Trash", role: .destructive) { actions.delete(skill) }
            }
            .fixedSize()
            Spacer()
            Toggle("Trusted", isOn: Binding(get: { SkillCenter.shared.isTrusted(skill) }, set: { SkillCenter.shared.setTrusted($0, skill) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("A trusted skill runs after a short countdown instead of asking first. Any change to the skill turns trust off.")
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
    }

    private var parameters: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Parameters")
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                ForEach(manifest.parameters, id: \.name) { parameter in
                    GridRow {
                        Text(parameter.displayLabel).font(.system(size: 13, weight: .medium))
                        Text(describe(parameter)).font(.system(size: 13)).foregroundStyle(.secondary)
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
        if parameter.required == true { parts.append("needed") }
        return parts.joined(separator: "  ·  ")
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Requests that lead here")
            ForEach(manifest.examples, id: \.self) { example in
                HStack(spacing: 6) {
                    Text(example).font(.system(size: 13))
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
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 340)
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
                .font(.system(size: 13))
            if !manifest.permissions.isEmpty {
                Text("macOS may ask you to allow: " + manifest.permissions.joined(separator: ", "))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            let versions = actions.versions(of: skill)
            if !versions.isEmpty {
                HStack(spacing: 8) {
                    Text("Earlier versions:").font(.system(size: 13)).foregroundStyle(.secondary)
                    ForEach(versions, id: \.self) { version in
                        Button("Restore \(version)") { actions.restore(skill, version: version) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Script  ·  \(manifest.entry)")
            Text(ScriptColors.attributed(skill.script.trimmingCharacters(in: .newlines)))
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// Light coloring for a shell script: comments, strings, variables.
enum ScriptColors {
    static func attributed(_ script: String) -> AttributedString {
        var result = AttributedString()
        for (index, line) in script.components(separatedBy: "\n").enumerated() {
            if index > 0 { result += AttributedString("\n") }
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.hasPrefix("#") || trimmed.hasPrefix("--") {
                var comment = AttributedString(line)
                comment.foregroundColor = .secondary
                result += comment
                continue
            }
            var piece = AttributedString(line)
            color(&piece, in: line, pattern: #""[^"\n]*"|'[^'\n]*'"#, with: Color(nsColor: .systemGreen))
            color(&piece, in: line, pattern: #"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"#, with: Color(nsColor: .systemBlue))
            result += piece
        }
        return result
    }

    private static func color(_ piece: inout AttributedString, in line: String, pattern: String, with color: Color) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
            guard let range = Range(match.range, in: line),
                  let lower = AttributedString.Index(range.lowerBound, within: piece),
                  let upper = AttributedString.Index(range.upperBound, within: piece) else { continue }
            piece[lower..<upper].foregroundColor = color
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

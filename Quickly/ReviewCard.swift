import AppKit
import Observation
import QuicklyKit
import SwiftUI

/// What the review card shows and edits: one skill and the arguments for one run.
@Observable
final class ReviewModel {
    let skill: Skill
    /// Set when this is a draft from a build that isn't in the library yet.
    let jobID: String?
    let notes: String
    let risk: RiskReport
    let denials: [BuildDenial]
    /// What a sandboxed trial run of the draft said.
    var proof: ProofResult?
    /// The request and what's been said since, for a draft.
    var request: String?
    var asks: [BuildAsk] = []
    /// Every argument as the text in its field.
    var texts: [String: String]
    var feedback = ""
    var dictating = false
    var dictateTick = 0
    var customizing = false
    var customizationDraft = false
    var privateInputs = Set<String>()
    /// Why an input couldn't be filled in, shown under it.
    var inputIssues: [String: String] = [:]
    var hasPrivateInput: Bool {
        !privateInputs.isEmpty || visibleParameters.contains { $0.context != nil && texts[$0.name]?.isEmpty == false }
    }
    let sourceApp = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
    var visibleParameters: [SkillParameter] {
        let raw = texts.mapValues { SkillValue.string($0) }
        return skill.manifest.parameters.filter { skill.manifest.isVisible($0, in: raw) }
    }
    var visibleTexts: [String: String] {
        let names = Set(visibleParameters.map(\.name))
        return texts.filter { names.contains($0.key) }
    }

    static func preferences(for skill: Skill) -> [String: String] {
        guard skill.manifest.parameters.contains(where: { $0.remember == true }) else { return [:] }
        let key = "skill.inputs." + SkillCenter.fingerprint(of: skill)
        return UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    func loadPreferences(excluding explicit: [String: SkillValue]) {
        let saved = Self.preferences(for: skill)
        for field in skill.manifest.parameters where field.remember == true {
            if explicit[field.name] == nil, let text = saved[field.name], case .success(let value) = field.check(.string(text)) {
                texts[field.name] = field.inputText(for: value)
            }
        }
    }

    func savePreferences(for saved: Skill, arguments: [String: SkillValue]) {
        let fields = saved.manifest.parameters.filter { $0.remember == true }
        guard !fields.isEmpty else { return }
        let key = "skill.inputs." + SkillCenter.fingerprint(of: saved)
        var stored = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        for field in fields where !privateInputs.contains(field.name) {
            if let value = arguments[field.name] { stored[field.name] = field.inputText(for: value) }
        }
        UserDefaults.standard.set(stored, forKey: key)
    }

    /// Puts selected text where the skill takes it, the same as pressing
    /// Selected text on the card: private, and never kept.
    func fill(selection: String?, into field: SkillParameter?) {
        guard let selection, let field else { return }
        switch field.check(.string(selection)) {
        case .success(let value):
            texts[field.name] = value.text
            privateInputs.insert(field.name)
        case .failure(let problem):
            inputIssues[field.name] = "The selected text " + problem.message + "."
        }
    }
    var trust = false
    /// Parameters the request didn't give. Their fields start empty.
    let missing: [String]
    let kind: BuildJob.Kind?
    /// For a fix: the script as it was when it failed.
    let previousScript: String?
    /// Set when this is a shared skill being looked at before it's added.
    var isImport = false
    var widgetReview: WidgetReview?
    var showsScript = true
    /// Bumped to move the keyboard to the Ask for Changes field.
    var feedbackFocusTick = 0
    /// The library already has a skill with this id.
    var replacesExisting = false

    init(skill: Skill, arguments: [String: SkillValue], missing: [String] = [], jobID: String? = nil, kind: BuildJob.Kind? = nil,
         notes: String = "", denials: [BuildDenial] = [], previousScript: String? = nil) {
        self.skill = skill
        self.jobID = jobID
        self.kind = kind
        self.notes = notes
        self.denials = denials
        self.missing = missing
        self.previousScript = previousScript
        risk = SkillValidator.scan(skill)
        var texts: [String: String] = [:]
        for parameter in skill.manifest.parameters {
            let isMissing = parameter.control == nil && parameter.remember != true && missing.contains(parameter.name) && parameter.type != .choice && parameter.type != .boolean
            let value = arguments[parameter.name] ?? parameter.default
            texts[parameter.name] = isMissing ? "" : value.map(parameter.inputText) ?? ""
        }
        self.texts = texts
        trust = jobID == nil && SkillCenter.shared.isTrusted(skill)
    }

    /// Lines the fix added and removed, for a quick look at what changed.
    var changes: [(sign: String, line: String)] {
        guard let previousScript else { return [] }
        let old = previousScript.components(separatedBy: "\n"), new = skill.script.components(separatedBy: "\n")
        return new.difference(from: old).map { change in
            switch change {
            case .insert(_, let line, _): ("+", line)
            case .remove(_, let line, _): ("-", line)
            }
        }
    }

    var isDraft: Bool { jobID != nil }

    /// The arguments, checked the same way the runner checks them.
    var checked: Result<[String: SkillValue], ArgumentProblems> {
        let empty = visibleParameters.filter { $0.control != nil && $0.default != nil && texts[$0.name]?.isEmpty == true }
        if !empty.isEmpty {
            return .failure(ArgumentProblems(empty.map { ArgumentProblem(parameter: $0.name, message: "is needed") }))
        }
        return skill.manifest.validate(texts.mapValues { .string($0) })
    }

    var summary: String {
        var known: [String: SkillValue] = [:]
        for parameter in visibleParameters {
            if let text = texts[parameter.name], case .success(let value) = parameter.check(.string(text)) { known[parameter.name] = value }
        }
        for field in visibleParameters where field.type == .string && field.control == nil {
            if let value = known[field.name]?.text, value.count > 80 || value.contains(where: \.isNewline) {
                let line = value.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                known[field.name] = .string(line.count > 80 || value.count > 400 ? String(line.prefix(80)) + "…" : line)
            }
        }
        return skill.manifest.summary(for: known)
    }

    func problem(for parameter: SkillParameter) -> String? {
        guard case .failure(let problems) = checked else { return nil }
        guard let issue = problems.problems.first(where: { $0.parameter == parameter.name }) else { return nil }
        return issue.message == "is needed" ? "Required" : parameter.displayLabel + " " + issue.message + "."
    }
}

/// The card where a skill is read and approved. Run is the only way a
/// skill that isn't trusted starts.
final class ReviewWindowController: NSObject, NSWindowDelegate {
    static let shared = ReviewWindowController()
    private var window: NSWindow?
    private(set) var model: ReviewModel?

    var windowNumber: Int { window?.windowNumber ?? 0 }

    /// Opens the card for a finished build.
    func show(job: BuildJob) {
        guard let draft = SkillCenter.shared.draft(for: job) else {
            ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle.fill", title: "Couldn’t open the skill",
                                          message: "Its files have changed or are missing.", duration: 10))
            return
        }
        let folder = SkillCenter.shared.folder(for: job)
        let previousFile = folder.appendingPathComponent("previous-" + draft.skill.manifest.entry)
        let previous = job.kind == .fix || job.customizes != nil ? try? String(contentsOf: previousFile, encoding: .utf8) : nil
        let model = ReviewModel(skill: draft.skill, arguments: draft.arguments, jobID: job.id, kind: job.kind, notes: draft.notes,
                         denials: job.denials, previousScript: previous)
        model.customizationDraft = job.customizes != nil
        model.proof = job.proof
        model.request = job.request
        model.asks = job.asks ?? []
        model.fill(selection: SkillCenter.shared.selection(for: job.id), into: draft.skill.manifest.selectionField)
        show(model)
    }

    /// Opens the card for a saved skill. `missing` are the parameters the
    /// request didn't give; their fields start empty, with the first one focused.
    func show(skill: Skill, arguments: [String: SkillValue] = [:], missing: [String] = [], customize: Bool = false,
              selection: String? = nil, into field: SkillParameter? = nil) {
        let model = ReviewModel(skill: skill, arguments: arguments, missing: missing)
        model.loadPreferences(excluding: arguments)
        model.fill(selection: selection, into: field ?? skill.manifest.selectionField)
        model.customizing = customize
        show(model)
    }

    func showWidget(_ review: WidgetReview, skill: Skill, changed: Bool = false) {
        let reason = changed ? "The skill changed. Check the inputs and access before updating." : "Choose the inputs for this Home widget."
        let model = ReviewModel(skill: skill, arguments: review.original?.arguments ?? [:],
                                notes: reason + " Open the panel to confirm the new view.")
        model.widgetReview = review
        show(model)
    }

    private func show(_ model: ReviewModel) {
        window?.close()
        self.model = model
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previousApp = front }
        let host = NSHostingController(rootView: ReviewView(model: model, actions: self))
        host.sizingOptions = [.preferredContentSize]
        // The card has no title bar and takes its own keyboard focus.
        let window = ReviewPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentViewController = host
        window.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.title = model.skill.manifest.title
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        window.setContentSize(host.view.fittingSize)
        window.layoutIfNeeded()
        if let screen = NSScreen.main {
            let size = window.frame.size
            let visible = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: (visible.midX - size.width / 2).rounded(),
                                          y: (visible.minY + (visible.height - size.height) * 0.62).rounded()))
        }
        self.window = window
        // Like the launcher, the card takes the keyboard without bringing the whole app forward,
        // so it always has focus the moment it appears, and the app behind stays where it was.
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.orderFrontRegardless()
        window.makeKey()
        // Once the card has drawn, the shadow can take its rounded shape.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak window] in window?.invalidateShadow() }
        guard !model.privateInputs.isEmpty else { return }
        // Focus selects what's in the field. A stray key shouldn't replace the text that was just filled in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak window] in
            guard let editor = window?.firstResponder as? NSTextView else { return }
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
    }

    func windowDidResize(_ notification: Notification) {
        // The shadow follows the card's rounded shape as it grows and shrinks.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.window?.invalidateShadow() }
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        model = nil
        if let importScratch { try? FileManager.default.removeItem(at: importScratch) }
        importScratch = nil
    }

    /// Every action on the card has a key.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let model else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53, flags.isEmpty {
            if model.customizing { model.customizing = false } else { cancel() }
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "d",
           model.customizing || model.isDraft {
            if !event.isARepeat { model.dictateTick += 1 }
            return true
        }
        if flags == [.command, .shift], event.keyCode == 51, model.isDraft {
            discard()
            return true
        }
        guard flags == .command else { return false }
        if event.keyCode == 36 || event.keyCode == 76 {
            if model.customizing || (model.customizationDraft && !model.feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { sendFeedback() }
            else if model.customizationDraft { save() }
            else if model.isImport { addImport(replacing: false) } else { run() }
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "d": model.showsScript.toggle()
        case "t" where model.widgetReview == nil && !model.isImport && !model.skill.manifest.requestsContext && !model.customizing && !model.customizationDraft: model.trust.toggle()
        case "s" where model.isDraft && !model.isImport: save()
        case "l" where model.widgetReview == nil && !model.isImport:
            if !model.isDraft { model.customizing = true }
            model.feedbackFocusTick += 1
        case "w": cancel()
        default: return false
        }
        return true
    }

    private func close() {
        window?.close()
        // With the card gone, give the keyboard back to the app that had it, unless another Quickly window is up.
        if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { previousApp?.activate() }
        previousApp = nil
    }

    /// The app that was in front when the card opened.
    private var previousApp: NSRunningApplication?

    /// Shows a shared skill in full before anything is added.
    func show(importing file: URL) {
        do {
            let unpacked = try SkillStore.unpack(file)
            importScratch = unpacked.scratch
            let model = ReviewModel(skill: unpacked.skill, arguments: [:])
            model.isImport = true
            model.replacesExisting = SkillCenter.shared.skills.contains { $0.id == unpacked.skill.id }
            show(model)
        } catch {
            ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle.fill", title: "Couldn’t open that skill",
                                          message: error.localizedDescription.firstLine, duration: 10))
        }
    }

    private var importScratch: URL?

    func addImport(replacing: Bool) {
        guard let model, model.isImport else { return }
        let saved = SkillCenter.shared.add(imported: model.skill, replacing: replacing)
        close()
        if let saved {
            ToastCenter.shared.show(Toast(symbol: "tray.and.arrow.down.fill", title: "Added: \(saved.manifest.title)",
                                          message: "It will ask before it runs."))
        } else {
            saveFailed()
        }
    }

    // MARK: The buttons

    func run() {
        guard let model, !model.dictating, !model.customizing, !model.customizationDraft, !model.isImport, case .success(let arguments) = model.checked else { return }
        if let review = model.widgetReview {
            let center = SkillCenter.shared
            guard !model.hasPrivateInput, model.skill.supportsWidget, center.store.skill(id: model.skill.id) == model.skill,
                  review.original.map({ SkillWidgets.shared.pins.contains($0) }) ?? true else {
                ActionList.notify("Widget or skill changed. Open it again from Home.")
                return
            }
            close()
            center.run(model.skill, arguments: arguments, widgetReview: review)
            return
        }
        var skill = model.skill
        if let jobID = model.jobID {
            guard let saved = SkillCenter.shared.save(jobID) else { return saveFailed() }
            skill = saved
        }
        close()
        // Trust goes with the exact version that was just read and run.
        if model.trust != SkillCenter.shared.isTrusted(skill) { SkillCenter.shared.setTrusted(model.trust, skill) }
        model.savePreferences(for: skill, arguments: arguments)
        SkillCenter.shared.run(skill, arguments: arguments, privateInput: model.hasPrivateInput)
    }

    func save() {
        guard let model, !model.dictating, let jobID = model.jobID else { return }
        guard let saved = SkillCenter.shared.save(jobID) else { return saveFailed() }
        close()
        ToastCenter.shared.show(Toast(symbol: "tray.and.arrow.down.fill", title: "Saved: \(saved.manifest.title)",
                                      message: "Type its name in Quickly to run it."))
    }

    func sendFeedback() {
        guard let model, !model.dictating else { return }
        let feedback = model.feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !feedback.isEmpty else { return }
        if let jobID = model.jobID {
            SkillCenter.shared.askForChanges(jobID, feedback: feedback)
        } else if model.customizing {
            SkillCenter.shared.customize(model.skill, request: feedback)
        } else { return }
        close()
        ToastCenter.shared.show(Toast(symbol: "sparkles", title: "Working on your changes", message: "I’ll let you know when it’s ready."))
    }

    /// Lets Claude take one look it was refused, then come back with the skill.
    func allowOnce(_ denial: BuildDenial) {
        guard let model, let jobID = model.jobID, denial.allowOnceRule != nil else { return }
        SkillCenter.shared.allowOnce(jobID, denial)
        close()
        ToastCenter.shared.show(Toast(symbol: "hand.thumbsup", title: "Allowed once", message: "Claude is taking that look. I’ll let you know when it’s ready."))
    }

    func discard() {
        guard let model, let jobID = model.jobID else { return close() }
        close()
        SkillCenter.shared.discard(jobID)
    }

    func cancel() {
        close()
    }

    private func saveFailed() {
        ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle.fill", title: "Couldn’t save the skill",
                                      message: model?.customizationDraft == true ? "Check for changes to the saved skill and start a new preview." : "The skills folder couldn’t be written.", duration: 10))
    }
}

/// The card's window. It has no title bar, so it says for itself that it
/// can take the keyboard, and it offers every key to the controller first.
final class ReviewPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKey?(event) == true || super.performKeyEquivalent(with: event)
    }
}

/// Keep short choices on one line. Measure every title at the selected weight
/// so changing selection never changes the layout. Longer phrases get rows.
private struct ChoiceControl: View {
    let parameter: SkillParameter
    let values: [String]
    let labels: [String: String]?
    @Binding var selection: String
    let isFocused: Bool

    private func label(_ value: String) -> String { labels?[value] ?? value }

    func step(_ delta: Int) {
        guard !values.isEmpty else { return }
        let index = values.firstIndex(of: selection) ?? (delta > 0 ? -1 : 0)
        selection = values[(index + delta + values.count) % values.count]
    }

    var body: some View {
        Group {
            if values.count <= 5 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 2) {
                        ForEach(values, id: \.self) { value in
                            let title = parameter.type == .choice ? parameter.controlTitle(for: value) : label(value)
                            HStack(spacing: 5) {
                                if let symbol = parameter.symbols?[value] { Image(systemName: symbol) }
                                Text(title)
                            }
                                .font(.instrument(size: 13, weight: .semibold))
                                .fixedSize()
                                .padding(.horizontal, 11)
                                .frame(minWidth: 54, maxWidth: .infinity, minHeight: 29)
                                .foregroundStyle(selection == value ? QuicklyStyle.canvas : QuicklyStyle.ink)
                                .background(selection == value ? QuicklyStyle.accent : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                                .onTapGesture { selection = value }
                                .help(label(value))
                        }
                    }
                    VStack(spacing: 2) {
                        ForEach(values, id: \.self) { value in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: selection == value ? "checkmark.circle.fill" : "circle")
                                if let symbol = parameter.symbols?[value] { Image(systemName: symbol) }
                                Text(label(value)).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .font(.instrument(size: 13, weight: .medium))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(selection == value ? QuicklyStyle.selection : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                            .onTapGesture { selection = value }
                        }
                    }
                }
            } else {
                Menu {
                    ForEach(values, id: \.self) { value in
                        Button { selection = value } label: {
                            if selection == value { Label(label(value), systemImage: "checkmark") }
                            else { Text(label(value)) }
                        }
                    }
                } label: {
                    HStack {
                        Text(selection.isEmpty ? "Choose…" : label(selection))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.instrument(size: 11))
                    }
                }
                .menuStyle(.button).menuIndicator(.hidden)
                .buttonStyle(ActionStyle(kind: .quiet))
            }
        }
        .padding(3)
        .background(QuicklyStyle.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(isFocused ? QuicklyStyle.accent.opacity(0.44) : QuicklyStyle.line))
    }
}

/// Key equivalents sit next to their actions so the card needs no legend.
private struct KeyHint: View {
    let keys: String
    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(keys)
            .font(.instrument(size: 11, weight: .medium))
            .opacity(0.8)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

private struct ReviewView: View {
    @Bindable var model: ReviewModel
    let actions: ReviewWindowController
    @State private var voice = Dictation()
    @State private var advanced = false
    @State private var measuredHeight: CGFloat = 0
    @FocusState private var feedbackFocused: Bool
    @FocusState private var focusedParameter: String?

    private var manifest: SkillManifest { model.skill.manifest }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Keep the action bar visible even for a tall panel or a skill
            // with several source files.
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if model.customizing { customization }
                    if !manifest.parameters.isEmpty { arguments }
                    if model.hasPrivateInput {
                        Label("The skill gets these inputs when you run it. Quickly skips Activity for this run.", systemImage: "lock")
                            .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        facts.frame(maxWidth: .infinity, alignment: .leading)
                        disclosure
                    }
                    preview
                    if !model.changes.isEmpty { diff }
                    if model.showsScript { script }
                    otherFiles
                    if model.isDraft, let request = model.request, !model.asks.isEmpty {
                        BuildThread(request: request, asks: model.asks).padding(.vertical, 2)
                    }
                    if model.isDraft { changes }
                }
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measuredHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(measuredHeight > 0 ? measuredHeight : 360, (NSScreen.main?.visibleFrame.height ?? 800) - 186))
            Divider().opacity(0.6)
            buttons
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background { Rectangle().fill(QuicklyStyle.ink.opacity(0.025)) }
        }
        .font(.instrument(size: 13))
        .foregroundStyle(QuicklyStyle.ink)
        .tint(QuicklyStyle.accent)
        .buttonStyle(ActionStyle())
        .toggleStyle(SwitchStyle())
        .frame(width: min(654, (NSScreen.main?.visibleFrame.width ?? 800) - 72))
        .background {
            QuicklyStyle.canvas.overlay {
                LinearGradient(colors: [QuicklyStyle.ink.opacity(0.05), .clear], startPoint: .topLeading, endPoint: .center)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: QuicklyStyle.launcherRadius))
        .overlay(RoundedRectangle(cornerRadius: QuicklyStyle.launcherRadius).strokeBorder(QuicklyStyle.ink.opacity(0.19)))
        // The window draws no shadow of its own: a borderless window's shadow is square.
        // This one follows the card, and is cut away behind it so it can't darken the card.
        .background {
            RoundedRectangle(cornerRadius: QuicklyStyle.launcherRadius)
                .fill(.black)
                .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
                .mask {
                    Rectangle()
                        .padding(-60)
                        .overlay { RoundedRectangle(cornerRadius: QuicklyStyle.launcherRadius).blendMode(.destinationOut) }
                        .compositingGroup()
                }
        }
        .padding(.horizontal, 36)
        .padding(.top, 24)
        .padding(.bottom, 44)
        .onAppear {
            model.showsScript = model.isDraft || model.isImport || SkillCenter.shared.needsFullLook(model.skill)
            // The keyboard starts on the first thing the request left open, or the first field.
            if !model.customizing {
                let focusable = model.visibleParameters.filter { ![SkillControl.files, .multiple, .date, .time].contains($0.control) }
                focusedParameter = focusable.first { model.missing.contains($0.name) && !model.privateInputs.contains($0.name) }?.name
                    ?? focusable.first { model.texts[$0.name]?.isEmpty != false }?.name
                    ?? focusable.first?.name
            }
            if model.visibleParameters.contains(where: { $0.advanced == true && model.problem(for: $0) != nil }) { advanced = true }
        }
        .onChange(of: model.feedbackFocusTick) { feedbackFocused = true }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if model.isImport || model.isDraft {
                    Image(systemName: model.isImport ? "square.and.arrow.down" : manifest.isPanel ? "macwindow" : "terminal")
                        .font(.instrument(size: 18, weight: .medium))
                        .frame(width: 38, height: 38)
                        .plate(radius: 10)
                } else {
                    Image(nsImage: VeilArt(title: manifest.title).image(size: 60))
                }
            }
            .accessibilityHidden(true)
            .help(manifest.title)
            VStack(alignment: .leading, spacing: 4) {
                if let review = model.widgetReview {
                    Text(review.original.map { "Edit Widget · " + $0.title } ?? "Add Widget · " + manifest.title)
                        .font(.instrument(size: 12, weight: .medium))
                        .foregroundStyle(QuicklyStyle.secondary)
                } else if model.isImport || model.isDraft {
                    let status = model.isImport ? "Shared skill" : model.kind == .fix ? "Proposed fix"
                        : model.kind == .extend ? "Updated skill" : "New skill"
                    Text(status + "  ·  " + manifest.title)
                        .font(.instrument(size: 12, weight: .medium))
                        .foregroundStyle(QuicklyStyle.secondary)
                }
                let summary = model.summary
                Text(summary.isEmpty ? manifest.title : summary)
                    .font(.instrument(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if !model.notes.isEmpty {
                    Text(model.notes)
                        .font(.instrument(size: 13))
                        .foregroundStyle(QuicklyStyle.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if model.widgetReview == nil && !model.isDraft && !model.isImport && !model.customizing {
                Spacer(minLength: 0)
                Button("Customize", systemImage: "slider.horizontal.3") { model.customizing = true }
                    .buttonStyle(ActionStyle(kind: .quiet)).fixedSize().help("Customize this skill (⌘L)")
            }
        }
    }

    private var arguments: some View {
        // Keep related fields aligned. When a prompt needs more than a
        // short label column, put the labels above the inputs as a group.
        let labelWidth: CGFloat = 108
        let font = NSFont.instrument(ofSize: 13, weight: .medium)
        let stacked = model.visibleParameters.contains {
            ($0.displayLabel as NSString).size(withAttributes: [.font: font]).width > labelWidth
        }
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        let fields = model.visibleParameters
        let extra = fields.filter { $0.advanced == true }
        func rows(_ parameters: [SkillParameter]) -> some View {
            ForEach(parameters, id: \.name) { parameter in
                layout {
                    Text(parameter.displayLabel)
                        .fontWeight(.medium)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: stacked ? nil : labelWidth, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        control(for: parameter)
                        if let problem = model.problem(for: parameter) {
                            Text(problem)
                                .foregroundStyle(QuicklyStyle.secondary)
                                .font(.instrument(size: 11, weight: .medium))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        return VStack(alignment: .leading, spacing: stacked ? 14 : 10) {
            rows(fields.filter { $0.advanced != true })
            if !extra.isEmpty {
                Button("Advanced options", systemImage: advanced ? "chevron.down" : "chevron.right") {
                    advanced.toggle()
                }.buttonStyle(ActionStyle(kind: .quiet))
                rows(advanced ? extra : extra.filter { model.problem(for: $0) != nil })
            }
        }
        .font(.instrument(size: 13))
    }

    @ViewBuilder
    private func control(for parameter: SkillParameter) -> some View {
        let text = Binding(get: { model.texts[parameter.name] ?? "" }, set: { model.texts[parameter.name] = $0 })
        switch parameter.type {
        case .choice:
            choice(parameter, values: parameter.values ?? [], labels: parameter.labels, text: text)
        case .boolean:
            choice(parameter, values: ["false", "true"], labels: ["false": "No", "true": "Yes"], text: text)
        default:
            SkillInput(field: parameter, model: model, focus: $focusedParameter, text: text)
        }
    }

    private var riskBadge: some View {
        let (title, symbol) = switch model.risk.level {
        case .low: ("Low risk", "checkmark.shield")
        case .medium: ("Medium risk", "exclamationmark.triangle")
        case .high: ("High risk", "exclamationmark.triangle.fill")
        }
        let high = model.risk.level == .high
        return Label(title, systemImage: symbol)
            .font(.instrument(size: 11, weight: .semibold))
            .foregroundStyle(high ? QuicklyStyle.canvas : QuicklyStyle.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(high ? QuicklyStyle.accent : QuicklyStyle.subtle, in: RoundedRectangle(cornerRadius: 7))
            .fixedSize()
    }

    private func choice(_ parameter: SkillParameter, values: [String], labels: [String: String]?, text: Binding<String>) -> some View {
        let control = ChoiceControl(parameter: parameter, values: values, labels: labels, selection: text, isFocused: focusedParameter == parameter.name)
        return control
            .onChange(of: text.wrappedValue) { _, _ in focusedParameter = parameter.name }
            .help("Use ← and → to change the choice. Tab moves to the next field.")
            .focusable(interactions: .edit)
            .focused($focusedParameter, equals: parameter.name)
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { control.step(-1); return .handled }
            .onKeyPress(.rightArrow) { control.step(1); return .handled }
            .onKeyPress(.space) { control.step(1); return .handled }
            .accessibilityElement()
            .accessibilityLabel(parameter.displayLabel)
            .accessibilityHint("Use the left and right arrows to change the selection.")
            .accessibilityValue(labels?[text.wrappedValue] ?? text.wrappedValue)
            .accessibilityAdjustableAction { direction in control.step(direction == .increment ? 1 : -1) }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                riskBadge
                if !model.risk.reasons.isEmpty {
                    Text(model.risk.reasons.joined(separator: ". ") + ".")
                        .foregroundStyle(QuicklyStyle.secondary)
                }
            }
            if !manifest.permissions.isEmpty || manifest.needsAdmin {
                Label {
                    let permissions = manifest.permissions.map { permission in
                        let prefix = "Automation: "
                        return permission.hasPrefix(prefix) ? "Automation access to " + permission.dropFirst(prefix.count) : permission
                    }
                    Text("May request " + (permissions + (manifest.needsAdmin ? ["your administrator password"] : [])).joined(separator: ", "))
                } icon: {
                    Image(systemName: "lock.shield")
                }
                .foregroundStyle(QuicklyStyle.secondary)
            }
            // A trial that failed says little: the sandbox itself may be why. Only a clean run is worth a line here.
            if let proof = model.proof, proof.succeeded {
                Label {
                    Text(proof.message.isEmpty ? "Ran once in a sandbox with no network and no way to change anything. It finished without a word."
                         : "Ran once in a sandbox with no network and no way to change anything, and said: “\(proof.message)”")
                } icon: {
                    Image(systemName: "checkmark.seal")
                }
                .foregroundStyle(QuicklyStyle.secondary)
            }
            if !model.denials.isEmpty {
                let askable = model.denials.filter { $0.allowOnceRule != nil }
                let refused = model.denials.count - askable.count
                if refused > 0 {
                    Label {
                        Text(refused == 1 ? "While building this, Claude asked to do 1 thing it isn’t allowed to. It was refused."
                             : "While building this, Claude asked to do \(refused) things it isn’t allowed to. They were refused.")
                    } icon: {
                        Image(systemName: "hand.raised")
                    }
                    .foregroundStyle(QuicklyStyle.secondary)
                    .help(model.denials.filter { $0.allowOnceRule == nil }.map { $0.tool + ": " + $0.what }.joined(separator: "\n"))
                }
                // Looking at something is different from doing something: these can be allowed, one at a time.
                ForEach(Array(askable.prefix(3).enumerated()), id: \.offset) { _, denial in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Label {
                            Text("Claude wanted a look it wasn’t allowed: ").foregroundStyle(QuicklyStyle.secondary)
                                + Text(verbatim: denial.plainWords.shortened(to: 90)).font(.system(size: 11, design: .monospaced))
                        } icon: {
                            Image(systemName: "eye")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Allow Once") { actions.allowOnce(denial) }.controlSize(.small).fixedSize()
                            .help("Claude does only this, then updates the skill and brings it back for review.")
                    }
                }
            }
        }
        .font(.instrument(size: 12))
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The real page, with the card's arguments, and quickly.run switched off.
    @ViewBuilder
    private var preview: some View {
        if manifest.isPanel, model.hasPrivateInput {
            Label("Panel preview paused to keep your inputs private.", systemImage: "eye.slash")
                .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
            if let domains = manifest.network, !domains.isEmpty {
                Text("This panel can reach " + domains.joined(separator: ", ")).font(.instrument(size: 11))
            }
        } else if manifest.isPanel, case .success(let checked) = model.checked {
            let size = PanelSession.size(for: manifest)
            let scale = min(1, 500 / size.width, 220 / size.height)
            VStack(alignment: .leading, spacing: 6) {
                Text("Preview")
                    .font(.instrument(size: 12, weight: .semibold))
                    .foregroundStyle(QuicklyStyle.secondary)
                ZStack {
                    PanelPreview(skill: model.skill, arguments: checked)
                        .frame(width: size.width, height: size.height)
                        .clipShape(RoundedRectangle(cornerRadius: manifest.panel?.transparent == true ? 0 : 14))
                        .scaleEffect(scale)
                        .frame(width: size.width * scale, height: size.height * scale)
                }
                .frame(maxWidth: .infinity)
                .frame(height: size.height * scale + 28)
                .plate(radius: 10)
                if let requests = manifest.requests, !requests.isEmpty {
                    Text("Preview uses no live data. Quickly asks before granting reads or sending changes.")
                        .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
                    ForEach(requests, id: \.name) { item in
                        Text(item.connection + "   " + item.method.rawValue + " " + item.path)
                            .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    }
                } else {
                    Text(manifest.network?.isEmpty == false
                     ? "This page can reach: " + manifest.network!.joined(separator: ", ")
                     : "This page can’t reach the network or your files.")
                        .font(.instrument(size: 11))
                        .foregroundStyle(QuicklyStyle.secondary)
                }
            }
        }
    }

    /// A panel's other text files: scripts, styles, and run.zsh.
    @ViewBuilder
    private var otherFiles: some View {
        if model.showsScript {
            ForEach(model.skill.extras.keys.sorted(), id: \.self) { name in
                VStack(alignment: .leading, spacing: 4) {
                    Text(name)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(QuicklyStyle.secondary)
                    if let text = String(data: model.skill.extras[name] ?? Data(), encoding: .utf8), !["png", "jpg", "jpeg", "gif", "webp", "woff2", "mp3", "wav", "m4a"].contains((name as NSString).pathExtension.lowercased()) {
                        ScrollView {
                            Text(text.trimmingCharacters(in: .newlines))
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        }
                        .frame(height: 150)
                        .plate()
                    } else {
                        Text("Not text (\((model.skill.extras[name] ?? Data()).count.formatted(.byteCount(style: .file))))")
                            .font(.instrument(size: 11))
                            .foregroundStyle(QuicklyStyle.secondary)
                    }
                }
            }
        }
    }

    private var disclosure: some View {
        Button {
            model.showsScript.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.instrument(size: 9, weight: .bold))
                    .rotationEffect(.degrees(model.showsScript ? 90 : 0))
                Text(manifest.isPanel ? "Source" : "Script")
                KeyHint("⌘D")
            }
        }
        .buttonStyle(ActionStyle(kind: .quiet))
        .fixedSize()
        .help(manifest.entry)
        .accessibilityLabel(model.showsScript ? "Hide source" : "Show source")
    }

    private var script: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(manifest.entry)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(QuicklyStyle.secondary)
            ScrollView {
                Text(ScriptColors.attributed(model.skill.script.trimmingCharacters(in: .newlines)))
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: min(manifest.isPanel ? 150 : 230, max(74, CGFloat(model.skill.script.split(separator: "\n").count) * 16 + 24)))
            .plate()
        }
    }

    private var diff: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What changed")
                .font(.instrument(size: 12, weight: .semibold))
                .foregroundStyle(QuicklyStyle.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(model.changes.enumerated()), id: \.offset) { _, change in
                        Text(change.sign + " " + change.line)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(change.sign == "+" ? QuicklyStyle.ink : QuicklyStyle.secondary)
                            .fontWeight(change.sign == "+" ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .frame(height: min(130, CGFloat(model.changes.count) * 16 + 22))
            .plate()
        }
    }

    private var customization: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Customize skill", systemImage: "slider.horizontal.3").font(.instrument(size: 13, weight: .semibold))
                Spacer()
                let library = SkillsBrowserController.shared
                let versions = library.versions(of: model.skill)
                if let previous = versions.first, let original = versions.last {
                    Menu("Version \(manifest.version)") {
                        Button("Undo last change") { restore(previous) }
                        Button("Restore original") { restore(original) }
                    }.fixedSize()
                }
            }
            requestField
            Text("Claude edits a copy. You can try the changes before you apply them.")
                .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13).plate(radius: 12)
        .onAppear { feedbackFocused = true }
    }

    private func restore(_ version: Int) {
        if SkillsBrowserController.shared.restore(model.skill, version: version),
           let skill = SkillCenter.shared.store.skill(id: manifest.id) {
            actions.show(skill: skill, customize: true)
        }
    }

    private func dictateChanges() {
        if !voice.active {
            let prefix = model.feedback.isEmpty ? "" : model.feedback + " "
            voice.onChange = { [weak voice, weak model] in model?.dictating = voice?.active == true }
            voice.onPreview = { [weak model] words in model?.feedback = prefix + words }
            voice.onText = { [weak model] words in model?.feedback = prefix + words }
        }
        voice.toggle()
    }

    private var requestField: some View {
        HStack(spacing: 6) {
            TextField("Describe a change, like “Add icons to each choice”", text: $model.feedback, axis: .vertical)
                .lineLimit(1...5)
                .inputStyle()
                .focused($feedbackFocused)
                .disabled(model.dictating)
                .onSubmit { actions.sendFeedback() }
            Button(action: dictateChanges) {
                Image(systemName: model.dictating ? "stop.fill" : "mic.fill").frame(width: 14, height: 16)
            }
            .help(model.dictating ? "Finish dictation (⇧⌘D)" : "Dictate changes (⇧⌘D)")
            .accessibilityLabel(model.dictating ? "Finish dictation" : "Dictate changes")
        }
        .font(.instrument(size: 13))
        .onChange(of: model.dictateTick) { dictateChanges() }
        .onDisappear { voice.cancel() }
    }

    private var changes: some View {
        HStack(spacing: 8) {
            requestField
            Button("Ask for Changes") { actions.sendFeedback() }
                .disabled(model.dictating || model.feedback.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var canRun: Bool {
        if case .success = model.checked { return true }
        return false
    }

    private var cancelButton: some View {
        Button(action: actions.cancel) {
            HStack(spacing: 8) { Text("Cancel"); KeyHint("esc") }
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if model.customizing {
                Button("Back") { model.customizing = false }
                Spacer()
                Button { actions.sendFeedback() } label: { HStack { Text("Create Preview"); KeyHint("⌘↩") } }
                    .buttonStyle(ActionStyle(kind: .primary))
                    .disabled(model.dictating || model.feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else if model.customizationDraft {
                Button("Discard", role: .destructive) { actions.discard() }
                Spacer()
                cancelButton
                Button { actions.save() } label: {
                    HStack {
                        Text("Apply Changes")
                        if model.feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { KeyHint("⌘↩") }
                    }
                }
                .buttonStyle(ActionStyle(kind: .primary))
                .disabled(model.dictating)
            } else if let review = model.widgetReview {
                Text("Home won’t change until you confirm.")
                    .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                Spacer()
                cancelButton
                Button(action: actions.run) {
                    HStack { Text(review.action); KeyHint("⌘↩") }
                }
                .buttonStyle(ActionStyle(kind: .primary))
                .disabled(!canRun || model.hasPrivateInput)
            } else if model.isImport {
                Text(model.replacesExisting ? "A skill with this ID already exists." : "Asks before every run.")
                    .font(.instrument(size: 12))
                    .foregroundStyle(QuicklyStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                cancelButton
                if model.replacesExisting {
                    Button("Replace Mine") { actions.addImport(replacing: true) }
                }
                Button {
                    actions.addImport(replacing: false)
                } label: {
                    HStack { Text(model.replacesExisting ? "Add as a Copy" : "Add Skill"); KeyHint("⌘↩") }
                }
                .buttonStyle(ActionStyle(kind: .primary))
                .fixedSize()
            } else {
                if manifest.requestsContext {
                    Label("Review every run", systemImage: "hand.raised").font(.instrument(size: 11))
                } else {
                    Toggle(isOn: $model.trust) {
                        HStack(spacing: 6) { Text("Trust skill"); KeyHint("⌘T").foregroundStyle(QuicklyStyle.secondary) }
                    }
                    .help("A trusted skill can run immediately. Press ⌥Return in the launcher to review it first. Changes reset trust.")
                }
                Spacer(minLength: 0)
                if model.isDraft {
                    Button("Discard", role: .destructive) { actions.discard() }
                        .help("Discard this draft (⇧⌘Delete)")
                    Button(action: actions.save) {
                        HStack { Text(model.kind == .fix ? "Save Fix" : "Save Without Running"); KeyHint("⌘S") }
                    }
                } else {
                    cancelButton
                }
                Button(action: actions.run) {
                    HStack(spacing: 8) { Text(model.kind == .fix ? "Run Again" : "Run"); KeyHint("⌘↩") }
                }
                .buttonStyle(ActionStyle(kind: .primary))
                .disabled(!canRun)
            }
        }
    }
}

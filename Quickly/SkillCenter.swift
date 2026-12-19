import AppKit
import QuicklyKit

/// A request that went to Claude Code to become a skill.
struct BuildJob: Codable, Identifiable {
    enum State: String, Codable {
        case queued, building, ready, failed, cancelled, saved, discarded
    }

    var id: String
    var request: String
    var created: Date
    var state: State
    /// What Claude is doing now: "Searching the web".
    var progress = ""
    var sessionID: String?
    var costUSD = 0.0
    /// Tool calls the session asked for and was refused.
    var denials: [BuildDenial] = []
    var report: BuildReport?
    var title: String?
    var failure: String?
}

/// One finished run, for the history list.
struct RunRecord: Codable {
    var id: String
    var skillID: String
    var summary: String
    var arguments: [String: SkillValue]
    var started: Date
    var seconds: Double
    var succeeded: Bool
    var message: String
    var code: String?
    var detail: String?
    var logTail: [String]
}

/// A skill that's running now.
final class ActiveRun {
    let run: SkillRun
    let summary: String
    /// When a waiting skill will act, for the countdown.
    var endsAt: Date?

    init(run: SkillRun, summary: String) {
        self.run = run
        self.summary = summary
    }

    var id: String { run.id }

    /// "9:41", or "1:02:03" past an hour.
    var countdown: String? {
        guard let endsAt else { return nil }
        let left = max(0, Int(endsAt.timeIntervalSinceNow.rounded(.up)))
        return left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60)
            : String(format: "%d:%02d", left / 60, left % 60)
    }
}

/// Owns the skills library, the build jobs and the running skills.
///
/// The rule everything here keeps: a build only writes files, and a skill
/// only runs from `run(_:arguments:)`, which the review card calls when Run
/// is pressed. No toast, build result or timer calls it.
final class SkillCenter {
    static let shared = SkillCenter()
    static let maxBuilds = 2
    static let modelKey = "buildModel"

    let store: SkillStore
    private let jobsFolder: URL
    private let helpers: URL
    private let scratch: URL
    private let historyFile: URL

    private(set) var skills: [Skill] = []
    private(set) var jobs: [BuildJob] = []
    private(set) var running: [ActiveRun] = []
    private(set) var history: [RunRecord] = []
    private var builds: [String: BuildRun] = [:]
    private var pendingPrompts: [String: (prompt: String, resume: String?)] = [:]
    private var retried: Set<String> = []
    private var observers: [() -> Void] = []
    /// Set by the app: opens the review card for a finished build.
    var showReview: ((BuildJob) -> Void)?

    private init() {
        let support = AppDelegate.supportFolder
        store = SkillStore(root: support.appendingPathComponent("Skills", isDirectory: true))
        jobsFolder = support.appendingPathComponent("jobs", isDirectory: true)
        helpers = support.appendingPathComponent("bin", isDirectory: true)
        scratch = support.appendingPathComponent("runs", isDirectory: true)
        historyFile = support.appendingPathComponent("run-history.json")
        try? SkillHelpers.install(into: helpers)
        reloadSkills()
        loadJobs()
        history = (try? JSONDecoder.withDates.decode([RunRecord].self, from: Data(contentsOf: historyFile))) ?? []
    }

    func observe(_ change: @escaping () -> Void) {
        observers.append(change)
    }

    private func changed() {
        for observer in observers { observer() }
    }

    var buildModel: String {
        UserDefaults.standard.string(forKey: Self.modelKey) ?? "sonnet"
    }

    // MARK: Skills

    func reloadSkills() {
        skills = store.load().skills
    }

    /// Saved skills whose title or examples have every word of the query.
    func skills(matching query: String, limit: Int) -> [Skill] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty, limit > 0 else { return [] }
        return Array(skills.filter { skill in
            let text = ([skill.manifest.title] + skill.manifest.examples).joined(separator: "\n").lowercased()
            return words.allSatisfy { text.contains($0) }
        }.prefix(limit))
    }

    // MARK: Jobs

    /// Finished builds nobody has looked at yet.
    var waiting: [BuildJob] { jobs.filter { $0.state == .ready } }
    var building: [BuildJob] { jobs.filter { $0.state == .building || $0.state == .queued } }

    func job(_ id: String) -> BuildJob? {
        jobs.first { $0.id == id }
    }

    func folder(for job: BuildJob) -> URL {
        jobsFolder.appendingPathComponent(job.id, isDirectory: true)
    }

    private func loadJobs() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: jobsFolder, includingPropertiesForKeys: nil)) ?? []
        jobs = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("job.json")),
                  var job = try? JSONDecoder.withDates.decode(BuildJob.self, from: data) else { return nil }
            if job.state == .building || job.state == .queued {
                job.state = .failed
                job.failure = "Quickly quit while this was building."
            }
            return job
        }.sorted { $0.created > $1.created }
    }

    private func update(_ id: String, _ change: (inout BuildJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
        let job = jobs[index]
        let folder = folder(for: job)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder.withDates.encode(job).write(to: folder.appendingPathComponent("job.json"), options: .atomic)
        changed()
    }

    /// Hands a request to Claude Code to build, and returns at once.
    @discardableResult
    func ask(_ request: String) -> BuildJob {
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted).dateSeparator(.omitted))
        let job = BuildJob(id: stamp + "-" + UUID().uuidString.prefix(6).lowercased(), request: request, created: Date(), state: .queued)
        jobs.insert(job, at: 0)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        pendingPrompts[job.id] = (SkillBuilder.prompt(for: request, macOS: "\(version.majorVersion).\(version.minorVersion)"), nil)
        update(job.id) { _ in }
        startQueued()
        return job
    }

    /// Sends the user's feedback on a draft back to the same session.
    func askForChanges(_ id: String, feedback: String) {
        guard let job = job(id), job.state == .ready else { return }
        pendingPrompts[id] = (SkillBuilder.changesPrompt(feedback: feedback), job.sessionID)
        retried.remove(id)
        update(id) {
            $0.state = .queued
            $0.progress = ""
        }
        startQueued()
    }

    private func startQueued() {
        while builds.count < Self.maxBuilds, let next = jobs.last(where: { $0.state == .queued && builds[$0.id] == nil }),
              let pending = pendingPrompts[next.id] {
            pendingPrompts[next.id] = nil
            start(next.id, prompt: pending.prompt, resume: pending.resume)
        }
    }

    private func start(_ id: String, prompt: String, resume: String?) {
        guard let job = job(id) else { return }
        update(id) {
            $0.state = .building
            $0.progress = "Starting"
        }
        let folder = folder(for: job)
        let model = buildModel
        // Placeholder so the slot is taken while Claude Code is being found.
        Task {
            let path: String
            switch await ClaudeService.shared.locate() {
            case .success(let found): path = found
            case .failure(let failure):
                finish(id, failed: failure.title + ". " + failure.message)
                return
            }
            guard self.job(id)?.state == .building else { return }
            builds[id] = BuildRun(
                executable: path, jobFolder: folder,
                arguments: SkillBuilder.arguments(prompt: prompt, model: model, resume: resume),
                onEvent: { event in Task { @MainActor in SkillCenter.shared.handle(event, for: id) } },
                completion: { result in Task { @MainActor in SkillCenter.shared.finish(id, result: result) } })
        }
    }

    private func handle(_ event: BuildEvent, for id: String) {
        switch event {
        case .started(let sessionID): update(id) { $0.sessionID = sessionID }
        case .progress(let text): update(id) { $0.progress = text }
        case .denied(let denial): update(id) { $0.denials.append(denial) }
        }
    }

    private func finish(_ id: String, result: BuildResult) {
        builds[id] = nil
        defer { startQueued() }
        guard let job = job(id) else { return }
        update(id) {
            $0.sessionID = result.sessionID ?? $0.sessionID
            $0.denials = result.denials
        }
        if result.cancelled || job.state == .cancelled {
            update(id) { $0.state = .cancelled }
            return
        }
        let reply: ClaudeReply
        switch result.reply {
        case .success(let got): reply = got
        case .failure(let failure):
            finish(id, failed: failure.title + ". " + failure.message)
            return
        }
        update(id) { $0.costUSD += reply.costUSD }
        guard let report = try? reply.decode(BuildReport.self) else {
            finish(id, failed: "Claude finished without handing back a skill.")
            return
        }
        switch SkillBuilder.draft(in: folder(for: job), report: report) {
        case .success(let draft):
            update(id) {
                $0.state = .ready
                $0.report = report
                $0.title = draft.skill.manifest.title
                $0.progress = ""
            }
            announceReady(id, title: draft.skill.manifest.title)
        case .failure(let problem):
            // One more try when it's something Claude can fix, with what was wrong.
            if problem.canRetry, !retried.contains(id), let sessionID = result.sessionID {
                retried.insert(id)
                start(id, prompt: SkillBuilder.retryPrompt(problem: problem.message), resume: sessionID)
            } else {
                finish(id, failed: problem.message)
            }
        }
    }

    private func finish(_ id: String, failed message: String) {
        builds[id] = nil
        update(id) {
            $0.state = .failed
            $0.failure = message
            $0.progress = ""
        }
        let request = job(id)?.request ?? ""
        ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle.fill", title: "Couldn’t build “\(request.shortened(to: 40))”",
                                      message: message.firstLine, duration: 10))
        startQueued()
    }

    func announceReady(_ id: String, title: String) {
        ToastCenter.shared.show(Toast(
            symbol: "sparkles", title: "Ready: \(title)", message: "Review it before it runs.", duration: 12,
            onClick: { [weak self] in self?.review(id) },
            action: .init(label: "Review") { [weak self] in self?.review(id) }))
    }

    /// Opens the review card. This is as far as a toast can take a skill.
    func review(_ id: String) {
        guard let job = job(id), job.state == .ready else { return }
        showReview?(job)
    }

    func draft(for job: BuildJob) -> SkillBuilder.Draft? {
        guard let report = job.report else { return nil }
        return try? SkillBuilder.draft(in: folder(for: job), report: report).get()
    }

    func cancelBuild(_ id: String) {
        update(id) { $0.state = .cancelled }
        pendingPrompts[id] = nil
        builds[id]?.cancel()
    }

    func discard(_ id: String) {
        update(id) { $0.state = .discarded }
    }

    /// Puts a reviewed draft in the library. Returns the saved skill.
    @discardableResult
    func save(_ id: String) -> Skill? {
        guard let job = job(id), var draft = draft(for: job)?.skill else { return nil }
        draft.manifest.origin = .init(createdBy: "claude", jobId: job.id, createdAt: job.created.formatted(.iso8601))
        guard let saved = try? store.save(draft) else { return nil }
        update(id) { $0.state = .saved }
        reloadSkills()
        changed()
        return saved
    }

    // MARK: Running

    /// Runs a skill. Called only when Run is pressed on the review card,
    /// with arguments that passed the manifest's checks.
    func run(_ skill: Skill, arguments: [String: SkillValue]) {
        guard case .success(let checked) = skill.manifest.validate(arguments) else { return }
        let id = UUID().uuidString.lowercased()
        let run = SkillRun(
            id: id, skill: skill, arguments: checked, helpers: helpers, scratch: scratch,
            onEvent: { event in Task { @MainActor in SkillCenter.shared.handle(event, forRun: id) } },
            completion: { outcome in Task { @MainActor in SkillCenter.shared.finish(run: id, outcome: outcome) } })
        running.append(ActiveRun(run: run, summary: skill.manifest.summary(for: checked)))
        changed()
    }

    private func handle(_ event: SkillEvent, forRun id: String) {
        guard let active = running.first(where: { $0.id == id }) else { return }
        switch event {
        case .scheduled(let seconds, _):
            active.endsAt = Date().addingTimeInterval(TimeInterval(seconds))
            ToastCenter.shared.show(Toast(symbol: "timer", title: active.summary, message: "Cancel it from the menu bar."))
        case .progress(let text):
            ToastCenter.shared.show(Toast(symbol: "ellipsis.circle", title: active.run.skill.manifest.title, message: text))
        }
        changed()
    }

    private func finish(run id: String, outcome: SkillOutcome) {
        guard let index = running.firstIndex(where: { $0.id == id }) else { return }
        let active = running.remove(at: index)
        let title = active.run.skill.manifest.title
        history.insert(RunRecord(id: id, skillID: active.run.skill.id, summary: active.summary, arguments: active.run.arguments,
                                 started: active.run.started, seconds: outcome.seconds, succeeded: outcome.succeeded,
                                 message: outcome.message, code: outcome.code?.rawValue, detail: outcome.detail,
                                 logTail: Array(outcome.log.suffix(200))), at: 0)
        history = Array(history.prefix(50))
        try? JSONEncoder.withDates.encode(history).write(to: historyFile, options: .atomic)
        if outcome.succeeded {
            ToastCenter.shared.show(Toast(symbol: "checkmark.circle.fill", title: title, message: outcome.message))
        } else if outcome.code == .cancelled {
            ToastCenter.shared.show(Toast(symbol: "xmark.circle.fill", title: "Cancelled", message: active.summary))
        } else {
            let message = [outcome.message, outcome.hint].compactMap { $0 }.joined(separator: " ")
            ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle.fill", title: "\(title) didn’t work",
                                          message: message, duration: 10))
        }
        changed()
    }

    /// Quitting ends every running skill and build. Nothing keeps going
    /// that the menu bar could no longer cancel.
    func stopEverything() {
        for active in running { active.run.cancelNow() }
        for build in builds.values { build.cancel() }
    }

    func cancelRun(_ id: String) {
        running.first { $0.id == id }?.run.cancel()
    }
}

extension JSONDecoder {
    static let withDates: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

extension JSONEncoder {
    static let withDates: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}

extension String {
    func shortened(to count: Int) -> String {
        self.count <= count ? self : prefix(count - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    var firstLine: String {
        split(separator: "\n").first.map(String.init) ?? self
    }
}

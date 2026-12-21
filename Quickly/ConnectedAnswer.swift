import AppKit
import Observation
import QuicklyKit
import SwiftUI

/// A question lives only for as long as its answer card. It never creates a
/// build job, a skill or a panel. The only network capability here is GET.
@Observable final class ConnectedAnswer {
    let question: String
    let services: [APIConnection]
    var progress = "Reading API documentation…"
    var pending: [APIQuestion.Plan.Read] = []
    var answer: String?
    var problem: String?
    var remember = true
    private var decision: CheckedContinuation<Bool, Never>?
    private var work: Task<Void, Never>?
    var onAnswer: ((String) -> Void)?

    init(question: String, services: [APIConnection]) {
        self.question = question
        self.services = services
    }

    func start() {
        problem = nil
        progress = "Reading API documentation…"
        work = Task {
            do {
                let cli = try await client()
                try Task.checkCancellation()
                let docs = try await Connections.reference(for: services)
                try Task.checkCancellation()
                progress = "Finding the right API requests…"
                let request = APIQuestion.planRequest(question, documentation: docs)
                let plan = try await cli.run(request).get().decode(APIQuestion.Plan.self)
                try Task.checkCancellation()
                try plan.validate(services: services)
                let store = Connections.shared
                guard services.allSatisfy(store.services.contains) else { throw APIProblem("Connection changed. Please ask again.") }
                let unapproved = plan.reads.filter { !store.permitsQuestion($0) }
                if !unapproved.isEmpty {
                    pending = unapproved
                    let approved = await withCheckedContinuation { decision = $0 }
                    guard approved else { return }
                    try Task.checkCancellation()
                    guard services.allSatisfy(store.services.contains) else { throw APIProblem("Connection changed. Please ask again.") }
                    if remember { store.allowQuestions(unapproved) }
                }
                var responses: [Data] = []
                for (index, read) in plan.reads.enumerated() {
                    try Task.checkCancellation()
                    guard let service = services.first(where: { $0.name == read.connection }) else { throw APIProblem("Connection unavailable.") }
                    guard store.permitsQuestion(read) || (!remember && unapproved.contains(where: { $0.connection == read.connection && $0.path == read.path })) else {
                        throw APIProblem("Read access was revoked.")
                    }
                    progress = "Reading \(service.name) · \(index + 1) of \(plan.reads.count)…"
                    let path = try plan.path(for: index, responses: responses)
                    let data = try await store.readForQuestion(service, path: path)
                    responses.append(data)
                }
                try Task.checkCancellation()
                progress = "Preparing your answer…"
                let selection = try APIQuestion.answerRequest(question, plan: plan, responses: responses)
                let result = try await cli.run(selection).get().decode(APIQuestion.Answer.self)
                try Task.checkCancellation()
                let text = try result.render(responses)
                answer = text
                onAnswer?(text)
            } catch {
                guard !Task.isCancelled else { return }
                if let failure = error as? ClaudeFailure {
                    problem = failure.title + ". " + failure.message
                } else if error is DecodingError {
                    problem = "Claude couldn’t match this question to the API. Try a more specific question."
                } else {
                    problem = error.localizedDescription
                }
            }
        }
    }

    private func client() async throws -> ClaudeCLI {
        let path = try await ClaudeService.shared.locate().get()
        return ClaudeCLI(executable: path, workingDirectory: AppDelegate.supportFolder.appendingPathComponent("claude"))
    }

    func decide(_ approved: Bool) {
        pending = []
        decision?.resume(returning: approved)
        decision = nil
    }

    func cancel() {
        work?.cancel()
        decide(false)
    }
}

struct ConnectedAnswerView: View {
    @Bindable var model: ConnectedAnswer
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(model.question, systemImage: "text.bubble").font(.instrument(size: 16, weight: .semibold))
                .lineLimit(4).fixedSize(horizontal: false, vertical: true)
            if let text = model.answer ?? model.problem {
                ViewThatFits(in: .vertical) {
                    result(text).fixedSize(horizontal: false, vertical: true)
                    ScrollView { result(text) }
                }.frame(maxHeight: 270).groupPanel()
            } else if !model.pending.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Allow these reads?", systemImage: "lock").fontWeight(.semibold)
                    Text("Claude receives field names and types. Quickly uses the values locally. No changes will be sent.")
                        .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(model.pending.enumerated()), id: \.offset) { _, read in
                                let origin = model.services.first(where: { $0.name == read.connection })?.origin ?? ""
                                Text(verbatim: "GET " + origin + read.path).font(.system(size: 11, design: .monospaced))
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: min(160, CGFloat(model.pending.count) * 42))
                    Toggle("Remember these routes for future questions", isOn: $model.remember)
                }.groupPanel()
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.progress)
                }.groupPanel()
            }
            HStack {
                Text(model.services.map(\.name).joined(separator: " + ")).font(.instrument(size: 12))
                    .foregroundStyle(QuicklyStyle.secondary).lineLimit(1)
                Spacer()
                if let text = model.answer {
                    if model.services.count == 1 {
                        Button("Make a Panel") {
                            close()
                            PanelEditor.show(request: model.question, source: model.services.first)
                        }
                    }
                    Button("Copy", systemImage: "doc.on.doc") { ActionList.copy(text); close() }
                    Button("Done", action: close).buttonStyle(ActionStyle(kind: .primary)).keyboardShortcut(.defaultAction)
                } else {
                    Button(model.problem == nil ? "Cancel" : "Close", action: close)
                    if !model.pending.isEmpty {
                        Button("Allow Reads") { model.decide(true) }.buttonStyle(ActionStyle(kind: .primary))
                    } else if model.problem != nil {
                        Button("Try Again") { model.start() }.buttonStyle(ActionStyle(kind: .primary))
                    }
                }
            }
        }
        .background { Button("Dismiss", action: close).keyboardShortcut(.cancelAction).hidden() }
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 18)
        .frame(width: 490).quicklyWindow()
    }

    private func result(_ text: String) -> some View {
        Text(verbatim: text).font(.instrument(size: 16)).lineSpacing(4).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

import AppKit
import QuicklyKit
import SwiftUI

/// The same build can be followed from its starting point and from Activity.
struct BuildSummary: View {
    var connectedOnly = false

    var body: some View {
        let jobs = SkillCenter.shared.jobs.filter { !connectedOnly || $0.connectionIDs?.isEmpty == false }
        let active = jobs.filter(\.active)
        let recent = jobs.first { !$0.active && $0.state != .discarded }
        let shown = active.isEmpty ? [recent].compactMap { $0 } : active
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Activity", systemImage: "waveform.path.ecg")
                    .font(.instrument(size: 14, weight: .semibold))
                Spacer()
                Button("View Activity", systemImage: "arrow.up.right") {
                    SkillsBrowserController.shared.showActivity(jobID: shown.first?.id)
                }.buttonStyle(ActionStyle(kind: .quiet))
            }
            ForEach(shown) { job in
                HStack(spacing: 12) {
                    BuildIndicator(job: job)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.title ?? job.request).font(.instrument(size: 13, weight: .semibold))
                            .lineLimit(1).help(job.request)
                        HStack(spacing: 6) {
                            Text(job.status).lineLimit(1)
                            if job.active {
                                Text("·")
                                BuildElapsed(job: job)
                            }
                        }.font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if job.state == .ready {
                        Button("Review") { SkillCenter.shared.review(job.id) }.buttonStyle(ActionStyle(kind: .primary))
                    } else {
                        Button(job.active ? "Watch" : "Details") {
                            SkillsBrowserController.shared.showActivity(jobID: job.id)
                        }.buttonStyle(ActionStyle(kind: job.active ? .primary : .secondary))
                    }
                }.groupPanel()
            }
        }
    }
}

struct BuildIndicator: View {
    let job: BuildJob

    private var symbol: String {
        switch job.state {
        case .building: "sparkles"
        case .queued: "clock"
        case .ready: "doc.text.magnifyingglass"
        case .asking: "questionmark.bubble"
        case .saved: "checkmark"
        case .failed: "exclamationmark.triangle"
        case .discarded, .cancelled: "xmark"
        }
    }

    var body: some View {
        Group {
            if job.state == .building {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol).font(.instrument(size: 15, weight: .medium))
            }
        }.frame(width: 34, height: 34).plate(radius: 10).accessibilityHidden(true)
    }
}

struct BuildElapsed: View {
    let job: BuildJob
    var body: some View {
        let start = job.steps?.last(where: { $0.kind == .phase && $0.text == "Queued" })?.time ?? job.created
        Text(timerInterval: start...Date.distantFuture, countsDown: false)
            .monospacedDigit().fixedSize().accessibilityLabel("Elapsed time")
    }
}

struct BuildTimeline: View {
    let job: BuildJob
    @State private var previous: [BuildStep] = []

    var body: some View {
        let steps = job.steps ?? previous
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Build activity").font(.instrument(size: 14, weight: .semibold))
                Spacer()
                Text("Newest first").font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
            }
            if !steps.isEmpty {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(steps.indices.reversed(), id: \.self) { index in
                        let step = steps[index]
                        HStack(alignment: .top, spacing: 10) {
                            Text(step.time.formatted(date: .omitted, time: .standard))
                                .font(.instrument(size: 11)).monospacedDigit().foregroundStyle(QuicklyStyle.secondary)
                                .frame(width: 80, alignment: .trailing).padding(.top, 2)
                            Image(systemName: symbol(step)).frame(width: 16, height: 16)
                                .foregroundStyle(index == steps.count - 1 ? QuicklyStyle.accent : QuicklyStyle.secondary)
                            Text(verbatim: step.text)
                                .font(.instrument(size: 13, weight: step.kind == .phase ? .semibold : .regular))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(.vertical, 9)
                        if index != 0 { Divider().opacity(0.55) }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 3).plate(radius: 12)
            } else {
                Text("No recorded steps for this build.").foregroundStyle(QuicklyStyle.secondary)
            }
        }
        .task(id: job.id) {
            guard job.steps == nil else { return }
            let url = SkillCenter.shared.folder(for: job).appendingPathComponent("transcript.jsonl")
            let created = job.created
            let work = Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [BuildStep]() }
                return BuildStep.replay(data, created: created)
            }
            previous = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        }
    }

    private func symbol(_ step: BuildStep) -> String {
        switch step.kind {
        case .phase: "circle.fill"
        case .warning: "hand.raised"
        case .message: "text.bubble"
        case .tool: "terminal"
        }
    }
}

/// The quick guess at what's being built, shown until the real thing is ready.
struct BuildSketchCard: View {
    let sketch: BuildSketch

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text(sketch.title).font(.instrument(size: 15, weight: .semibold))
                Text("Sketch").font(.instrument(size: 10, weight: .semibold)).textCase(.uppercase)
                    .padding(.horizontal, 6).padding(.vertical, 2).plate(radius: 5)
                    .help("A first guess from a quick call. The finished skill may differ.")
            }
            Text(sketch.summary).font(.instrument(size: 13)).fixedSize(horizontal: false, vertical: true)
            Text(sketch.line).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupPanel()
        .accessibilityElement(children: .combine)
    }
}

/// The build's one question, with its options and room for another answer.
struct BuildQuestionCard: View {
    let job: BuildJob
    let question: BuildQuestion
    @State private var own = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(question.text, systemImage: "questionmark.bubble").font(.instrument(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let notes = job.report?.notes, !notes.isEmpty {
                Text(notes).font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(question.options, id: \.self) { option in
                Button(option) { SkillCenter.shared.answer(job.id, with: option) }
                    .buttonStyle(ActionStyle(kind: .secondary))
            }
            HStack {
                TextField("Answer", text: $own, prompt: Text("Or type your own answer")).inputStyle()
                    .onSubmit { SkillCenter.shared.answer(job.id, with: own) }
                Button("Send") { SkillCenter.shared.answer(job.id, with: own) }
                    .disabled(own.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .groupPanel()
    }
}

/// What was asked for and everything said since, oldest first.
struct BuildThread: View {
    let request: String
    let asks: [BuildAsk]
    var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            line("text.bubble", "You asked", request)
            ForEach(Array(asks.enumerated()), id: \.offset) { _, ask in
                switch ask.kind {
                case .request: line("text.bubble", "You asked", ask.text)
                case .answer: line("questionmark.bubble", "Claude asked", ask.text)
                case .change: line("arrow.triangle.2.circlepath", "You asked for a change", ask.text)
                case .allow: line("hand.thumbsup", "You allowed once", ask.text)
                }
            }
            if let result { line("checkmark.circle", "Result", result) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ symbol: String, _ label: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(QuicklyStyle.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.instrument(size: 11, weight: .medium)).foregroundStyle(QuicklyStyle.secondary)
                Text(verbatim: text).font(.instrument(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The panel as Claude writes it: reloads each time the page is saved.
struct BuildLivePreview: View {
    let job: BuildJob

    var body: some View {
        if let page = SkillCenter.shared.pageInProgress(for: job) {
            let width = CGFloat(page.skill.manifest.panel?.width ?? 420), height = CGFloat(page.skill.manifest.panel?.height ?? 320)
            let scale = min(1, 420 / width, 320 / height)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Taking shape").font(.instrument(size: 14, weight: .semibold))
                    Spacer()
                    Text((job.pageRevision ?? 0) == 1 ? "Saved once" : "Saved \(job.pageRevision ?? 0) times")
                        .font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary)
                }
                PanelPreview(skill: page.skill, arguments: page.arguments, revision: job.pageRevision ?? 0)
                    .frame(width: width, height: height)
                    .clipShape(.rect(cornerRadius: 12))
                    .scaleEffect(scale)
                    .frame(width: width * scale, height: height * scale)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Preview of the panel being built")
                Text("A live preview of Claude’s work in progress. Buttons that would run something are switched off.")
                    .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
            }
        }
    }
}

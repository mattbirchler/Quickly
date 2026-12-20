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

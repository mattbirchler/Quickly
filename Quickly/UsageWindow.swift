import AppKit
import Charts
import QuicklyKit
import SwiftUI

/// Monthly and yearly reports of what Quickly was used for. Type "usage"
/// in the launcher. Every `Metric` is listed, so a new one shows up here
/// without any change to this file.
final class UsageWindowController: NSObject {
    static let shared = UsageWindowController()
    private var window: NSWindow?

    var windowNumber: Int { window?.windowNumber ?? 0 }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: UsageView()))
            window.title = "Usage"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.setContentSize(NSSize(width: 560, height: 720))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        window?.showInFront()
    }

    /// Asks first: there's no getting the counts back.
    static func clearAfterAsking() {
        let alert = NSAlert()
        alert.messageText = "Clear all usage counts?"
        alert.informativeText = "This removes every count Quickly has kept on this Mac. It can’t be undone."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Clear").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { UsageStore.shared.clear() }
    }
}

struct UsageView: View {
    private let store = UsageStore.shared
    /// Set before the window first opens to start on the year.
    static var startsOnYear = false
    @State private var period = UsagePeriod(UsageView.startsOnYear ? .year : .month, containing: Date())

    private var kind: Binding<UsagePeriod.Kind> {
        Binding(get: { period.kind }, set: { new in
            guard new != period.kind else { return }
            // A year opens on the month's year. A month opens on this month
            // when it's this year, and on December of a year gone by.
            let now = UsagePeriod(.month, containing: Date())
            period = new == .year ? .year(period.year) : period.year == now.year ? now : .month(year: period.year, month: 12)
        })
    }

    var body: some View {
        let report = store.log.report(for: period)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeading(symbol: "chart.bar", title: "Usage", subtitle: "What you do with Quickly, counted on this Mac.")
                controls
                if report.isEmpty {
                    Text(store.enabled ? "Nothing counted in \(period.title())." : "Usage counting is off. Turn it on in Settings → General.")
                        .foregroundStyle(QuicklyStyle.secondary).groupPanel()
                } else {
                    headline(report)
                    chart(report)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 16) {
                        ForEach(Metric.withTopLists.filter { !report.top($0).isEmpty }, id: \.self) { metric in
                            top(metric, in: report)
                        }
                    }
                    ForEach(Metric.Group.allCases, id: \.self) { group in
                        counts(group, in: report)
                    }
                }
                Text("Quickly keeps counts and the names of apps, skills and emoji. It never keeps what you type, say or give to a skill.")
                    .font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(28)
        }
        .quicklyWindow()
    }

    private var isCurrent: Bool { period == UsagePeriod(period.kind, containing: Date()) }

    private var controls: some View {
        HStack(spacing: 8) {
            ChoiceBar(selection: kind, items: UsagePeriod.Kind.allCases.map { ($0.rawValue, $0) })
            Spacer()
            Button { period = period.previous } label: { Image(systemName: "chevron.left") }
                .disabled(!store.log.hasDays(before: period))
                .accessibilityLabel("Previous \(period.kind.rawValue.lowercased())")
            Text(period.title()).font(.instrument(size: 14, weight: .semibold)).monospacedDigit()
                .frame(minWidth: 124)
            Button { period = period.next } label: { Image(systemName: "chevron.right") }
                .disabled(isCurrent)
                .accessibilityLabel("Next \(period.kind.rawValue.lowercased())")
        }
    }

    private func headline(_ report: UsageReport) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // The period still under way has nothing fair to be compared with yet.
            tile(report.actions.formatted(), "Things done", isCurrent ? nil : report.change())
            tile(report.activeDays.formatted(), report.activeDays == 1 ? "Day used" : "Days used", "of \(period.dayCount())")
            if let busiest = report.busiestDay {
                tile(busiest.date.formatted(.dateTime.month(.abbreviated).day()), "Busiest day", "\(busiest.actions.formatted()) things done")
            }
        }
    }

    private func tile(_ value: String, _ label: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.instrument(size: 24, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).rolls(with: value)
            Text(label).font(.instrument(size: 12, weight: .medium))
            Text(detail ?? " ").font(.instrument(size: 11)).foregroundStyle(QuicklyStyle.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .groupPanel()
        .accessibilityElement(children: .combine)
    }

    private func chart(_ report: UsageReport) -> some View {
        let byDay = period.kind == .month
        // Thirty-one day numbers don't fit under the bars. Every fifth does.
        let labels = report.bars.filter { !byDay || $0.index == 1 || $0.index % 5 == 0 }.map(\.label)
        return VStack(alignment: .leading, spacing: 10) {
            Text(byDay ? "Things done each day" : "Things done each month").font(.instrument(size: 13, weight: .semibold))
            Chart(report.bars) { bar in
                BarMark(x: .value(byDay ? "Day" : "Month", bar.label), y: .value("Things done", bar.actions))
                    .foregroundStyle(QuicklyStyle.accent)
                    .cornerRadius(2)
            }
            .chartXAxis {
                AxisMarks { value in
                    if let label = value.as(String.self), labels.contains(label) {
                        AxisValueLabel().font(.instrument(size: 10)).foregroundStyle(QuicklyStyle.secondary)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(QuicklyStyle.line)
                    AxisValueLabel().font(.instrument(size: 10)).foregroundStyle(QuicklyStyle.secondary)
                }
            }
            .frame(height: 130)
        }
        .groupPanel()
    }

    private func top(_ metric: Metric, in report: UsageReport) -> some View {
        let rows = report.top(metric)
        let most = max(1, rows.first?.count ?? 1)
        return VStack(alignment: .leading, spacing: 9) {
            Text(metric.topTitle ?? "").font(.instrument(size: 13, weight: .semibold)).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows) { row in
                    VStack(spacing: 4) {
                        HStack {
                            Text(row.name).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(row.count.formatted()).monospacedDigit().rolls(with: row.count).foregroundStyle(QuicklyStyle.secondary)
                        }
                        GeometryReader { proxy in
                            Capsule().fill(QuicklyStyle.accent.opacity(0.7))
                                .frame(width: max(3, proxy.size.width * CGFloat(row.count) / CGFloat(most)))
                        }
                        .frame(height: 3)
                        .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .groupPanel()
        }
    }

    private func counts(_ group: Metric.Group, in report: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(group.rawValue).font(.instrument(size: 13, weight: .semibold)).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Metric.allCases.filter { $0.group == group }, id: \.self) { metric in
                    let count = report.total(metric)
                    HStack {
                        Text(metric.title)
                        Spacer(minLength: 8)
                        Text(count.formatted()).monospacedDigit().rolls(with: count)
                    }
                    .foregroundStyle(count == 0 ? QuicklyStyle.secondary : QuicklyStyle.ink)
                    .accessibilityElement(children: .combine)
                }
            }
            .groupPanel()
        }
    }
}

private extension View {
    /// For a number that changes in place: its digits roll to the new value
    /// rather than swapping. With Reduce Motion on, it swaps.
    func rolls(with value: some Equatable) -> some View { modifier(Rolling(value: value)) }
}

private struct Rolling<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var isStill

    func body(content: Content) -> some View {
        content.contentTransition(isStill ? .identity : .numericText()).animation(isStill ? nil : .snappy(duration: 0.32), value: value)
    }
}

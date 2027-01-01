import Foundation

/// Everything Quickly counts. A new feature adds a case here, and the app
/// calls `Usage.record` with it at the moment the feature does its job.
/// The Usage window lists every case, so nothing else needs to change.
///
/// The raw value is what's written to disk. Renaming a case loses its history.
public enum Metric: String, CaseIterable, Codable, Sendable {
    case launcherOpened
    case emojiPickerOpened
    case clipboardOpened
    case actionMenuOpened
    case searchMiss
    case exampleTried

    case appOpened
    case settingsPaneOpened
    case fileOpened
    case websiteOpened
    case quicklinkOpened
    case windowSwitched
    case linkFollowed
    case spotlightSearch
    case eventOpened
    case meetingJoined

    case calculation
    case emojiPicked
    case clipPasted
    case textEdited
    case dictation
    case terminalCommand
    case themeApplied
    case settingsExported
    case settingsImported
    case updateCheck
    case macCommand
    case windowMoved
    case menuCommand
    case snippetPasted
    case shortcutRun

    case skillRun
    case skillRequested
    case skillSaved
    case claudeAsked
    case apiQuestion

    public enum Group: String, CaseIterable, Sendable {
        case launcher = "Launcher"
        case opened = "Opened"
        case tools = "Tools"
        case skills = "Skills and Claude"
    }

    public var group: Group {
        switch self {
        case .launcherOpened, .emojiPickerOpened, .clipboardOpened, .actionMenuOpened, .searchMiss, .exampleTried, .linkFollowed: .launcher
        case .appOpened, .settingsPaneOpened, .fileOpened, .websiteOpened, .quicklinkOpened, .windowSwitched, .spotlightSearch, .eventOpened, .meetingJoined: .opened
        case .calculation, .emojiPicked, .clipPasted, .textEdited, .dictation, .terminalCommand, .themeApplied, .settingsExported, .settingsImported, .updateCheck, .macCommand, .windowMoved, .menuCommand, .shortcutRun, .snippetPasted: .tools
        case .skillRun, .skillRequested, .skillSaved, .claudeAsked, .apiQuestion: .skills
        }
    }

    /// The label beside the number: "Apps opened  214".
    public var title: String {
        switch self {
        case .launcherOpened: "Launcher opened"
        case .emojiPickerOpened: "Emoji picker opened"
        case .clipboardOpened: "Clipboard history opened"
        case .actionMenuOpened: "Action menu opened"
        case .searchMiss: "Searches that found nothing"
        case .exampleTried: "Examples tried"
        case .appOpened: "Apps opened"
        case .settingsPaneOpened: "System Settings panes opened"
        case .fileOpened: "Files opened"
        case .websiteOpened: "Web pages and searches"
        case .quicklinkOpened: "Quicklinks opened"
        case .windowSwitched: "Windows switched to"
        case .linkFollowed: "quickly:// links followed"
        case .shortcutRun: "Shortcuts run"
        case .snippetPasted: "Snippets pasted"
        case .settingsExported: "Settings exported"
        case .settingsImported: "Settings imported"
        case .updateCheck: "Update checks"
        case .spotlightSearch: "Spotlight searches"
        case .eventOpened: "Calendar events opened"
        case .meetingJoined: "Meetings joined"
        case .calculation: "Answers copied"
        case .emojiPicked: "Emoji picked"
        case .clipPasted: "Clips pasted"
        case .textEdited: "Text edits"
        case .dictation: "Dictations"
        case .terminalCommand: "Terminal commands"
        case .themeApplied: "Themes applied"
        case .macCommand: "Mac commands"
        case .windowMoved: "Windows moved"
        case .menuCommand: "Menu commands"
        case .skillRun: "Skills run"
        case .skillRequested: "Skills requested"
        case .skillSaved: "Skills saved"
        case .claudeAsked: "Ask Claude requests"
        case .apiQuestion: "API questions"
        }
    }

    /// The heading for this metric's most-used names, for metrics that keep
    /// them. Only names already shown in Quickly are kept: an app, a skill,
    /// an emoji. Never anything typed, dictated or passed to a skill.
    public var topTitle: String? {
        switch self {
        case .appOpened: "Top apps"
        case .skillRun: "Top skills"
        case .emojiPicked: "Top emoji"
        case .settingsPaneOpened: "Top settings panes"
        case .macCommand: "Top Mac commands"
        case .shortcutRun: "Top shortcuts"
        default: nil
        }
    }

    /// True when the metric is something Quickly did for you. Opening the
    /// launcher or a menu is a step on the way, and a miss is the opposite.
    /// The metrics with a list of names, in the order the lists are shown.
    public static let withTopLists: [Metric] = {
        let first: [Metric] = [.appOpened, .skillRun, .emojiPicked]
        return first + allCases.filter { $0.topTitle != nil && !first.contains($0) }
    }()

    public var isAction: Bool {
        switch self {
        case .launcherOpened, .emojiPickerOpened, .clipboardOpened, .actionMenuOpened, .searchMiss, .exampleTried, .linkFollowed: false
        default: true
        }
    }
}

/// Counts per local calendar day. A day holds a number for each metric and,
/// for the metrics that keep names, a number for each name.
public struct UsageLog: Codable, Sendable, Equatable {
    public struct Day: Codable, Sendable, Equatable {
        /// By `Metric.rawValue`, so a file from a newer or older build still reads.
        public var counts: [String: Int] = [:]
        public var items: [String: [String: Int]] = [:]
    }

    /// By day: "2026-12-21".
    public private(set) var days: [String: Day] = [:]

    /// The most names one metric keeps in one day. Counts carry on past it.
    static let maxItemsPerDay = 200
    static let maxItemLength = 80

    public init() {}

    public var isEmpty: Bool { days.isEmpty }

    public mutating func record(_ metric: Metric, item: String? = nil, count: Int = 1,
                                at date: Date = Date(), calendar: Calendar = .current) {
        guard count > 0 else { return }
        let key = Self.dayKey(date, calendar: calendar)
        days[key, default: Day()].counts[metric.rawValue, default: 0] += count
        guard metric.topTitle != nil, let name = item?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
        let short = String(name.prefix(Self.maxItemLength))
        let known = days[key]?.items[metric.rawValue]
        guard known?[short] != nil || (known?.count ?? 0) < Self.maxItemsPerDay else { return }
        days[key]?.items[metric.rawValue, default: [:]][short, default: 0] += count
    }

    public mutating func clear() { days = [:] }

    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(forDay key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// The first and last years with anything recorded.
    public var years: ClosedRange<Int>? {
        let all = days.keys.compactMap { Int($0.prefix(4)) }
        guard let first = all.min(), let last = all.max() else { return nil }
        return first...last
    }

    /// True when something was recorded before the period began.
    public func hasDays(before period: UsagePeriod) -> Bool {
        days.keys.contains { $0 < period.prefix }
    }

    // MARK: Reports

    public func report(for period: UsagePeriod, calendar: Calendar = .current) -> UsageReport {
        var report = UsageReport(period: period)
        var perBar: [String: Int] = [:]
        var busiest: (key: String, count: Int)?
        for (key, day) in days where key.hasPrefix(period.prefix) {
            var actions = 0
            for (name, count) in day.counts {
                guard let metric = Metric(rawValue: name) else { continue }
                report.totals[metric, default: 0] += count
                if metric.isAction { actions += count }
            }
            for (name, items) in day.items {
                guard let metric = Metric(rawValue: name) else { continue }
                for (item, count) in items { report.items[metric, default: [:]][item, default: 0] += count }
            }
            if !day.counts.isEmpty { report.activeDays += 1 }
            report.actions += actions
            perBar[String(key.dropFirst(period.prefix.count).prefix(2)), default: 0] += actions
            // Ties go to the earlier day, so the answer doesn't depend on dictionary order.
            if actions > 0, actions > busiest?.count ?? 0 || (actions == busiest?.count && key < busiest?.key ?? "") {
                busiest = (key, actions)
            }
        }
        if let busiest, let date = Self.date(forDay: busiest.key, calendar: calendar) {
            report.busiestDay = .init(date: date, actions: busiest.count)
        }
        report.bars = period.barLabels(calendar: calendar).enumerated().map { index, label in
            UsageReport.Bar(index: index + 1, label: label, actions: perBar[String(format: "%02d", index + 1)] ?? 0)
        }
        report.previousActions = days.reduce(0) { sum, entry in
            guard entry.key.hasPrefix(period.previous.prefix) else { return sum }
            return sum + entry.value.counts.reduce(0) { $0 + ((Metric(rawValue: $1.key)?.isAction ?? false) ? $1.value : 0) }
        }
        return report
    }
}

/// One month or one year.
public enum UsagePeriod: Hashable, Sendable {
    case month(year: Int, month: Int)
    case year(Int)

    public enum Kind: String, CaseIterable, Sendable { case month = "Month", year = "Year" }

    public init(_ kind: Kind, containing date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month], from: date)
        switch kind {
        case .month: self = .month(year: parts.year ?? 0, month: parts.month ?? 1)
        case .year: self = .year(parts.year ?? 0)
        }
    }

    public var kind: Kind {
        switch self {
        case .month: .month
        case .year: .year
        }
    }

    public var year: Int {
        switch self {
        case .month(let year, _), .year(let year): year
        }
    }

    /// What every day key in the period starts with. The dash after a month
    /// keeps "2026-1" from matching October.
    var prefix: String {
        switch self {
        case .month(let year, let month): String(format: "%04d-%02d-", year, month)
        case .year(let year): String(format: "%04d-", year)
        }
    }

    public var previous: UsagePeriod {
        switch self {
        case .month(let year, let month): month == 1 ? .month(year: year - 1, month: 12) : .month(year: year, month: month - 1)
        case .year(let year): .year(year - 1)
        }
    }

    public var next: UsagePeriod {
        switch self {
        case .month(let year, let month): month == 12 ? .month(year: year + 1, month: 1) : .month(year: year, month: month + 1)
        case .year(let year): .year(year + 1)
        }
    }

    /// "December 2026" or "2026".
    public func title(calendar: Calendar = .current) -> String {
        switch self {
        case .month(let year, let month):
            let names = calendar.standaloneMonthSymbols
            return (names.indices.contains(month - 1) ? names[month - 1] + " " : "") + String(year)
        case .year(let year): return String(year)
        }
    }

    /// "November" or "2025", for a sentence that already says which year.
    func shortTitle(calendar: Calendar) -> String {
        switch self {
        case .month(_, let month):
            let names = calendar.standaloneMonthSymbols
            return names.indices.contains(month - 1) ? names[month - 1] : title(calendar: calendar)
        case .year(let year): return String(year)
        }
    }

    /// How many days the period has.
    public func dayCount(calendar: Calendar = .current) -> Int {
        let start: Date?, unit: Calendar.Component
        switch self {
        case .month(let year, let month): (start, unit) = (calendar.date(from: DateComponents(year: year, month: month, day: 1)), .month)
        case .year(let year): (start, unit) = (calendar.date(from: DateComponents(year: year, month: 1, day: 1)), .year)
        }
        return start.flatMap { calendar.range(of: .day, in: unit, for: $0)?.count } ?? 0
    }

    /// A label for each bar: the days of the month, or the twelve months.
    func barLabels(calendar: Calendar) -> [String] {
        switch self {
        case .month(let year, let month):
            let first = calendar.date(from: DateComponents(year: year, month: month, day: 1))
            let count = first.flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 31
            return (1...count).map(String.init)
        case .year:
            return calendar.shortStandaloneMonthSymbols
        }
    }
}

public struct UsageReport: Sendable, Equatable {
    public struct Bar: Sendable, Equatable, Identifiable {
        /// The day of the month, or the month of the year, from 1.
        public let index: Int
        public let label: String
        public let actions: Int
        public var id: Int { index }
    }

    public struct Busiest: Sendable, Equatable {
        public let date: Date
        public let actions: Int
    }

    public struct Named: Sendable, Equatable, Identifiable {
        public let name: String
        public let count: Int
        public var id: String { name }
    }

    public let period: UsagePeriod
    public internal(set) var totals: [Metric: Int] = [:]
    var items: [Metric: [String: Int]] = [:]
    /// Everything Quickly did in the period: the sum of the action metrics.
    public internal(set) var actions = 0
    /// The same sum for the period before, to compare against.
    public internal(set) var previousActions = 0
    public internal(set) var activeDays = 0
    public internal(set) var busiestDay: Busiest?
    public internal(set) var bars: [Bar] = []

    public var isEmpty: Bool { totals.isEmpty }

    public func total(_ metric: Metric) -> Int { totals[metric] ?? 0 }

    /// The most-used names for a metric, most first, ties in name order.
    public func top(_ metric: Metric, limit: Int = 5) -> [Named] {
        (items[metric] ?? [:]).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map { Named(name: $0.key, count: $0.value) }
    }

    /// "Up 12% from November", or nil with nothing to compare. Only fair
    /// once the period is over: three weeks of December against all of
    /// November always looks like a bad month.
    public func change(calendar: Calendar = .current) -> String? {
        guard previousActions > 0, actions > 0 else { return nil }
        let percent = Int((Double(actions - previousActions) / Double(previousActions) * 100).rounded())
        let earlier = period.previous.shortTitle(calendar: calendar)
        if percent == 0 { return "Same as \(earlier)" }
        return "\(percent > 0 ? "Up" : "Down") \(abs(percent))% from \(earlier)"
    }
}

/// Keeps a `UsageLog` in a JSON file. Reads once at launch; writes happen
/// off the main thread, a moment after the last change.
public final class UsageFile: @unchecked Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "quickly.usage", qos: .utility)
    private var pending: DispatchWorkItem?

    public init(url: URL) {
        self.url = url
    }

    public func load() -> UsageLog {
        guard let data = try? Data(contentsOf: url) else { return UsageLog() }
        return (try? JSONDecoder().decode(UsageLog.self, from: data)) ?? UsageLog()
    }

    public func save(_ log: UsageLog, after delay: TimeInterval = 2) {
        queue.async { [self] in
            pending?.cancel()
            let work = DispatchWorkItem { [self] in write(log) }
            pending = work
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    /// Writes before returning. For quitting, when a later write may never run.
    public func saveNow(_ log: UsageLog) {
        queue.sync {
            pending?.cancel()
            pending = nil
            write(log)
        }
    }

    private func write(_ log: UsageLog) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(log) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

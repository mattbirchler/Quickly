import AppKit
import Observation
import QuicklyKit

/// The one call a feature makes to be counted:
///
///     Usage.record(.appOpened, item: item.title)
///
/// Call it where the feature does its job, not where it's offered. `item`
/// is only kept for metrics with a `topTitle`, and should be a name Quickly
/// already shows: never typed text, dictated text or a skill's inputs.
enum Usage {
    static func record(_ metric: Metric, item: String? = nil) {
        UsageStore.shared.record(metric, item: item)
    }
}

/// Counts in memory, written a moment after they change. Recording is a
/// dictionary update, so it's safe on the launcher's hot path.
@Observable
final class UsageStore {
    static let shared = UsageStore()
    static let key = "recordUsage"
    /// A development build keeps its own counts, so testing a feature a
    /// hundred times never shows up in the real ones.
    static let isDevelopment = CommandLine.arguments.contains("--debug-commands")

    private let file: UsageFile
    private(set) var log: UsageLog
    /// Set by the benchmark, which opens the launcher 40 times on its own.
    var paused = false

    var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.key) }
    }

    private init() {
        let folder = Self.isDevelopment ? AppDelegate.supportFolder.appendingPathComponent("debug", isDirectory: true) : AppDelegate.supportFolder
        file = UsageFile(url: folder.appendingPathComponent("usage.json"))
        log = file.load()
        enabled = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
    }

    func record(_ metric: Metric, item: String? = nil) {
        guard enabled, !paused else { return }
        log.record(metric, item: item)
        file.save(log)
    }

    func clear() {
        log.clear()
        file.saveNow(log)
    }

    /// Quitting: the delayed write may never get its turn.
    func flush() { file.saveNow(log) }

    #if DEBUG
    /// Two years of made-up counts, for looking at the Usage window. Only
    /// ever written to the development file.
    func fillWithSample() {
        guard Self.isDevelopment else { return }
        var sample = UsageLog()
        var seed: UInt64 = 42
        func roll(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(max(1, limit)))
        }
        let apps = ["Safari", "Xcode", "Messages", "Mail", "Notes", "Music", "Terminal", "Finder"]
        let skills = ["Tea timer", "Sleep this Mac", "Resize images", "Dark mode"]
        let emoji = ["🎉", "😂", "👍", "❤️", "🫠", "👀"]
        let calendar = Calendar.current
        for back in 0..<540 {
            guard let date = calendar.date(byAdding: .day, value: -back, to: Date()), roll(10) > 1 else { continue }
            let busy = calendar.isDateInWeekend(date) ? 1 : 3
            for _ in 0..<(4 + roll(14 * busy)) { sample.record(.appOpened, item: apps[min(roll(apps.count), roll(apps.count))], at: date) }
            for _ in 0..<roll(3 * busy) { sample.record(.skillRun, item: skills[min(roll(skills.count), roll(skills.count))], at: date) }
            for _ in 0..<roll(5) { sample.record(.emojiPicked, item: emoji[roll(emoji.count)], at: date) }
            sample.record(.launcherOpened, count: 8 + roll(30 * busy), at: date)
            for metric in Metric.allCases where ![.appOpened, .skillRun, .emojiPicked, .launcherOpened].contains(metric) {
                sample.record(metric, item: metric == .settingsPaneOpened ? "Displays" : nil, count: roll(metric == .themeApplied ? 2 : 4), at: date)
            }
        }
        log = sample
        file.saveNow(log)
    }
    #endif
}

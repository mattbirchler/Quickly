import Foundation
import Testing
@testable import QuicklyKit

@Suite struct UsageTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func record(_ log: inout UsageLog, _ metric: Metric, _ item: String? = nil, count: Int = 1, on date: Date) {
        log.record(metric, item: item, count: count, at: date, calendar: calendar)
    }

    @Test func aMonthAddsUpItsDaysAndNothingElse() {
        var log = UsageLog()
        record(&log, .appOpened, "Safari", count: 3, on: day(2026, 12, 1))
        record(&log, .appOpened, "Safari", on: day(2026, 12, 21))
        record(&log, .appOpened, "Xcode", count: 2, on: day(2026, 12, 21))
        record(&log, .launcherOpened, count: 9, on: day(2026, 12, 21))
        record(&log, .appOpened, "Mail", count: 5, on: day(2026, 11, 30))
        record(&log, .appOpened, "Mail", count: 7, on: day(2026, 10, 2))
        let report = log.report(for: .month(year: 2026, month: 12), calendar: calendar)
        #expect(report.total(.appOpened) == 6)
        #expect(report.total(.launcherOpened) == 9)
        // Opening the launcher isn't something Quickly did for you.
        #expect(report.actions == 6)
        #expect(report.activeDays == 2)
        #expect(report.top(.appOpened) == [.init(name: "Safari", count: 4), .init(name: "Xcode", count: 2)])
        #expect(report.bars.count == 31)
        #expect(report.bars[0].actions == 3)
        #expect(report.bars[20].actions == 3)
        #expect(report.busiestDay == .init(date: calendar.startOfDay(for: day(2026, 12, 1)), actions: 3))
        #expect(report.previousActions == 5)
        #expect(report.change(calendar: calendar) == "Up 20% from November")
    }

    @Test func aYearHasTwelveBarsAndComparesWithTheYearBefore() {
        var log = UsageLog()
        record(&log, .skillRun, "Tea timer", count: 4, on: day(2026, 1, 15))
        record(&log, .emojiPicked, "🎉", count: 2, on: day(2026, 10, 3))
        record(&log, .skillRun, "Tea timer", count: 12, on: day(2025, 6, 1))
        let report = log.report(for: .year(2026), calendar: calendar)
        #expect(report.bars.map(\.actions) == [4, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0])
        #expect(report.bars.first?.label == "Jan")
        #expect(report.actions == 6)
        #expect(report.change(calendar: calendar) == "Down 50% from 2025")
        #expect(log.years == 2025...2026)
        #expect(log.hasDays(before: .year(2026)))
        #expect(!log.hasDays(before: .year(2025)))
        #expect(!log.hasDays(before: .month(year: 2025, month: 6)))
        #expect(log.hasDays(before: .month(year: 2025, month: 7)))
        #expect(log.report(for: .year(2024), calendar: calendar).isEmpty)
    }

    @Test func daysFollowTheLocalCalendar() {
        var log = UsageLog()
        record(&log, .calculation, on: day(2026, 12, 31, hour: 23))
        record(&log, .calculation, on: day(2027, 1, 1, hour: 0))
        #expect(log.days.keys.sorted() == ["2026-12-31", "2027-01-01"])
        #expect(log.report(for: .year(2026), calendar: calendar).total(.calculation) == 1)
        #expect(UsagePeriod.month(year: 2026, month: 12).next == .month(year: 2027, month: 1))
        #expect(UsagePeriod.month(year: 2027, month: 1).previous == .month(year: 2026, month: 12))
        #expect(UsagePeriod(.month, containing: day(2026, 2, 3), calendar: calendar).title(calendar: calendar) == "February 2026")
        #expect(log.report(for: .month(year: 2028, month: 2), calendar: calendar).bars.count == 29)
        #expect(UsagePeriod.month(year: 2028, month: 2).dayCount(calendar: calendar) == 29)
        #expect(UsagePeriod.year(2028).dayCount(calendar: calendar) == 366)
        #expect(Metric.withTopLists.prefix(2) == [.appOpened, .skillRun])
        #expect(Set(Metric.withTopLists) == Set(Metric.allCases.filter { $0.topTitle != nil }))
    }

    @Test func januaryDoesNotSwallowOctoberToDecember() {
        var log = UsageLog()
        record(&log, .fileOpened, on: day(2026, 1, 5))
        record(&log, .fileOpened, count: 4, on: day(2026, 10, 5))
        record(&log, .fileOpened, count: 4, on: day(2026, 11, 5))
        #expect(log.report(for: .month(year: 2026, month: 1), calendar: calendar).total(.fileOpened) == 1)
    }

    @Test func namesAreKeptOnlyWhereAMetricAsksForThem() {
        var log = UsageLog()
        let today = day(2026, 5, 5)
        record(&log, .terminalCommand, "rm -rf ~/secrets", on: today)
        record(&log, .websiteOpened, "example.com", on: today)
        record(&log, .appOpened, "  ", on: today)
        record(&log, .appOpened, String(repeating: "a", count: 300), on: today)
        let saved = log.days["2026-05-05"]
        #expect(saved?.counts == ["terminalCommand": 1, "websiteOpened": 1, "appOpened": 2])
        #expect(saved?.items.keys.sorted() == ["appOpened"])
        #expect(saved?.items["appOpened"]?.keys.first?.count == UsageLog.maxItemLength)
        for index in 0..<(UsageLog.maxItemsPerDay + 20) { record(&log, .emojiPicked, "emoji \(index)", on: today) }
        record(&log, .emojiPicked, "emoji 0", on: today)
        #expect(log.days["2026-05-05"]?.items["emojiPicked"]?.count == UsageLog.maxItemsPerDay)
        #expect(log.days["2026-05-05"]?.items["emojiPicked"]?["emoji 0"] == 2)
        #expect(log.report(for: .year(2026), calendar: calendar).total(.emojiPicked) == UsageLog.maxItemsPerDay + 21)
    }

    @Test func aFileFromAnotherBuildStillReads() throws {
        let json = #"{"days":{"2026-03-04":{"counts":{"appOpened":2,"somethingRemoved":9},"items":{"somethingRemoved":{"x":1}}}}}"#
        let log = try JSONDecoder().decode(UsageLog.self, from: Data(json.utf8))
        let report = log.report(for: .year(2026), calendar: calendar)
        #expect(report.totals == [.appOpened: 2])
        #expect(report.actions == 2)
        #expect(try JSONDecoder().decode(UsageLog.self, from: JSONEncoder().encode(log)) == log)
    }

    @Test func theFileRoundTrips() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString)/usage.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var log = UsageLog()
        record(&log, .skillRun, "Tea timer", on: day(2026, 7, 4))
        let file = UsageFile(url: url)
        #expect(file.load().isEmpty)
        file.saveNow(log)
        #expect(UsageFile(url: url).load() == log)
    }

    @Test func everyMetricHasItsOwnTitle() {
        #expect(Set(Metric.allCases.map(\.title)).count == Metric.allCases.count)
        #expect(Set(Metric.allCases.compactMap(\.topTitle)).count == Metric.allCases.filter { $0.topTitle != nil }.count)
        for group in Metric.Group.allCases { #expect(Metric.allCases.contains { $0.group == group }) }
    }

    /// The rule for new features: a metric that's declared is recorded. This
    /// reads the app's source for a `Usage.record(.name` call per case.
    @Test func everyMetricIsRecordedSomewhereInTheApp() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Quickly")
        let files = try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        let source = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        try #require(!source.isEmpty)
        for metric in Metric.allCases {
            let recorded = source.contains("Usage.record(.\(metric.rawValue),") || source.contains("Usage.record(.\(metric.rawValue))")
            #expect(recorded, "Nothing in Quickly/ calls Usage.record(.\(metric.rawValue))")
        }
    }
}

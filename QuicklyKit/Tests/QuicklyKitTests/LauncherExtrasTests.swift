import Foundation
import Testing
@testable import QuicklyKit

@Suite struct InlineArgumentTests {
    private var volume: SkillManifest {
        SkillManifest(id: "set-volume", title: "Set the volume", description: "Set output volume",
                      parameters: [SkillParameter(name: "level", type: .integer, default: .integer(50), min: 0, max: 100)],
                      summaryTemplate: "Set the volume to {level}", examples: ["set volume to 30", "volume 80 percent"])
    }

    private var power: SkillManifest {
        SkillManifest(id: "power", title: "Power action after a delay", description: "Shut down, restart or sleep",
                      parameters: [SkillParameter(name: "action", type: .choice, default: .string("shutdown"), values: ["shutdown", "restart", "sleep"],
                                                  labels: ["shutdown": "Shut down", "restart": "Restart", "sleep": "Sleep"]),
                                   SkillParameter(name: "minutes", type: .integer, default: .integer(10), min: 0, max: 1440)],
                      summaryTemplate: "{action} this Mac in {minutes} minutes",
                      examples: ["turn off my computer in 10 minutes", "restart in an hour", "sleep my mac in 20 minutes"], risk: .high)
    }

    @Test func readsANumber() {
        #expect(volume.inlineMatch(for: "volume 30") == InlineMatch(arguments: ["level": .integer(30)], summary: "Set the volume to 30",
                                                                    spans: [InlineSpan(parameter: "level", location: 7, length: 2)]))
        #expect(volume.inlineMatch(for: "set the volume to forty five percent")?.arguments == ["level": .integer(45)])
    }

    @Test func readsAChoiceAndADuration() {
        let match = power.inlineMatch(for: "sleep my mac in an hour and a half")
        #expect(match?.arguments == ["action": .string("sleep"), "minutes": .integer(90)])
        #expect(match?.summary == "Sleep this Mac in 90 minutes")
        #expect(power.inlineMatch(for: "shut down in 40 minutes")?.arguments == ["action": .string("shutdown"), "minutes": .integer(40)])
    }

    @Test func leavesUnclearRequestsToTheRouter() {
        #expect(volume.inlineMatch(for: "volume") == nil)
        #expect(volume.inlineMatch(for: "30") == nil)
        #expect(volume.inlineMatch(for: "brightness 30") == nil)
        #expect(volume.inlineMatch(for: "volume 300") == nil)
        #expect(volume.inlineMatch(for: "what is the volume at 30?") == nil)
        #expect(power.inlineMatch(for: "shut down at 11 pm") == nil)
        #expect(power.inlineMatch(for: "restart or sleep in 5 minutes") == nil)
    }

    @Test func anAliasNeedsNoTopic() {
        #expect(volume.inlineMatch(for: "30", topicRequired: false)?.arguments == ["level": .integer(30)])
    }
}

@Suite struct LauncherExtrasTests {
    @Test func aliasesAreUniqueShortWords() {
        var aliases = Aliases()
        #expect(aliases.set("V", for: "skill:set-volume") == nil)
        #expect(aliases.target(for: "v") == "skill:set-volume")
        #expect(aliases.set("v", for: "app:com.apple.Safari") != nil)
        #expect(aliases.set("two words", for: "app:com.apple.Safari") != nil)
        #expect(aliases.set("quit", for: "app:com.apple.Safari") != nil)
        #expect(aliases.resolve("v 30")?.rest == "30")
        #expect(aliases.resolve("volume 30") == nil)
        #expect(aliases.set("", for: "skill:set-volume") == nil)
        #expect(aliases.target(for: "v") == nil)
    }

    @Test func aliasesSurviveSaving() throws {
        var aliases = Aliases()
        _ = aliases.set("tt", for: "skill:tea-timer")
        let data = try JSONEncoder().encode(aliases)
        #expect(try JSONDecoder().decode(Aliases.self, from: data) == aliases)
    }

    @Test func fallbacksEncodeTheQuery() {
        let google = Fallback.defaults[1]
        #expect(google.url(for: "tea & biscuits?")?.absoluteString == "https://www.google.com/search?q=tea%20%26%20biscuits%3F")
        #expect(Fallback(title: "Bad", template: "http://example.com/{query}").problem != nil)
        #expect(Fallback(title: "Bad", template: "https://example.com/").problem != nil)
        #expect(Fallback.keyworded("gh quickly launcher", in: Fallback.defaults)?.rest == "quickly launcher")
        #expect(Fallback.keyworded("gh", in: Fallback.defaults) == nil)
        #expect(Fallback.keyworded("ghost town", in: Fallback.defaults) == nil)
    }

    @Test func missesCountRepeatsAndDropShortOnes() {
        var log = MissLog()
        log.record("co")
        log.record("conv")
        log.record("convert heic")
        log.record("Convert HEIC")
        log.record("kill process")
        #expect(log.entries.map(\.text) == ["kill process", "convert heic"])
        #expect(log.entries[1].count == 2)
        log.remove("kill process")
        #expect(log.entries.count == 1)
    }

    @Test func theSpeedBudgetFailsOnASlowLine() {
        let fine = SpeedBudget.Sample(median: 1.8, p95: 7)
        #expect(SpeedBudget(show: .init(median: 15, p95: 29), search: fine, emoji: fine).passed)
        // A busy Mac stretches the tail. A slower median is the launcher's own doing.
        let slow = SpeedBudget(show: .init(median: 15, p95: 29), search: .init(median: 4.2, p95: 9), emoji: fine)
        #expect(!slow.passed)
        #expect(slow.report.contains("FAIL search median"))
        #expect(slow.report.contains("PASS search p95"))
    }
}

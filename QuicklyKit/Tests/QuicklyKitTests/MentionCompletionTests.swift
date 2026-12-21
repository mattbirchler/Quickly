import Foundation
import Testing
@testable import QuicklyKit

struct MentionCompletionTests {
    private let shows = [
        KnownValue(value: "comfort-zone", label: "Comfort Zone"),
        KnownValue(value: "abc", label: "A Better Computer")
    ]

    private var stats: SkillManifest {
        SkillManifest(id: "stats", title: "Birchcast", description: "Show downloads", parameters: [
            SkillParameter(name: "view", type: .choice, default: .string("summary"), values: ["summary", "top", "apps"]),
            SkillParameter(name: "days", type: .integer, default: .integer(30), min: 1, max: 3650),
            SkillParameter(name: "show", type: .string, label: "Show", default: .string(""))
        ], summaryTemplate: "{view}")
    }

    private var completion: MentionCompletion { MentionCompletion(stats, known: ["show": shows]) }

    @Test func twoTabsThenReturn() throws {
        let menu = completion
        let names = menu.suggestions(for: "", match: nil)
        #expect(names.map(\.title) == ["Comfort Zone", "A Better Computer"])
        let show = try #require(names.first?.request)
        let match = try #require(menu.match(show))
        #expect(match.arguments == ["show": .string("comfort-zone")])
        let periods = menu.suggestions(for: show, match: match)
        #expect(periods.map(\.title) == ["7 days", "30 days", "90 days"])
        #expect(periods.filter(\.isDefault).map(\.title) == ["30 days"])
        // The first grey value is never a submitted argument.
        #expect(try stats.validate(match.arguments).get()["days"] == .integer(30))
        let request = try #require(periods.first?.request)
        let result = try #require(menu.match(request))
        #expect(result.arguments == ["show": .string("comfort-zone"), "days": .integer(7)])
        #expect(result.summary == "Comfort Zone · 7 days")
        #expect(menu.suggestions(for: request, match: result).isEmpty)
        #expect(stats.inlineMatch(for: request, topicRequired: false) == nil)
    }

    @Test func suffixAndFiltering() throws {
        let menu = completion
        let first = try #require(menu.suggestions(for: "coM", match: nil).first)
        #expect(first.suffix(after: "coM") == "fort Zone")
        #expect(first.suffix(after: "Comfort ") == "Zone")
        let period = try #require(menu.suggestions(for: "Comfort Zone", match: menu.match("Comfort Zone")).first)
        #expect(period.suffix(after: "Comfort Zone") == " 7 days")
        #expect(period.suffix(after: "Comfort Zone ") == "7 days")
        #expect(menu.suggestions(for: "a bet", match: nil).map(\.title) == ["A Better Computer"])
        #expect(menu.match("Com") == nil)
        #expect(menu.match("Comfort Zone tomorrow") == nil)
        #expect(menu.match("Comfort Zone 0 days") == nil)
        #expect(menu.match("Comfort Zone A Better Computer") == nil)
        #expect(menu.suggestions(for: "something else", match: nil).isEmpty)
    }

    @Test func adjustingOneValueKeepsTheOther() throws {
        let menu = completion
        let request = "A Better Computer 7 days"
        let matched = try #require(menu.match(request))
        let show = try #require(matched.spans.first)
        let days = try #require(matched.spans.last)
        #expect(menu.step(request, span: show, by: 1)?.request == "Comfort Zone 7 days")
        #expect(menu.step(request, span: days, by: 1)?.request == "A Better Computer 8 days")
        #expect(menu.step(request, span: days, by: -6)?.request == "A Better Computer 1 day")
        #expect(menu.step(request, span: days, by: -7) == nil)
    }

    @Test func namesWithNumbersPunctuationAndUnicode() throws {
        let name = "🎙 Studio 54!"
        let menu = MentionCompletion(stats, known: ["show": [
            KnownValue(value: "short", label: "🎙 Studio"), KnownValue(value: "full", label: name)
        ]])
        let request = name + " 30 days"
        let result = try #require(menu.match(request))
        #expect(result.arguments == ["show": .string("full"), "days": .integer(30)])
        #expect(result.spans.first?.length == name.utf16.count)
        #expect(result.spans.last?.location == name.utf16.count + 1)
    }

    @Test func duplicateNamesRequireAnExplicitPick() throws {
        let menu = MentionCompletion(stats, known: ["show": shows + [KnownValue(value: "other", label: "comfort zone")]])
        #expect(menu.isAmbiguous("Comfort Zone"))
        #expect(menu.match("Comfort Zone") == nil)
        let options = menu.suggestions(for: "Comfort Zone", match: nil)
        #expect(options.map(\.title) == ["Comfort Zone (comfort-zone)", "comfort zone (other)"])
        #expect(options.compactMap { menu.match($0.request)?.arguments["show"] } == [.string("comfort-zone"), .string("other")])
    }

    @Test func visibleChoicesAndBounds() throws {
        var skill = stats
        skill.parameters[1].max = 30
        skill.parameters[2].visibleWhen = SkillCondition(field: "view", equals: .string("top"))
        let menu = MentionCompletion(skill, known: ["show": shows])
        #expect(menu.suggestions(for: "", match: nil).map(\.title) == ["summary", "top", "apps"])
        #expect(menu.match("Comfort Zone") == nil)
        #expect(menu.suggestions(for: "top", match: menu.match("top")).map(\.title) == shows.map(\.label))
        let request = "top Comfort Zone"
        #expect(menu.suggestions(for: request, match: menu.match(request)).map(\.title) == ["7 days", "30 days"])
        skill.parameters[2].context = .selection
        skill.parameters[2].visibleWhen = nil
        let privateMenu = MentionCompletion(skill, known: ["show": shows])
        #expect(privateMenu.match("Comfort Zone") == nil)
        #expect(privateMenu.suggestions(for: "Com", match: nil).isEmpty)
    }

    @Test func aChoiceAtTheStartOfAnOrdinaryPhraseStillWorks() {
        let power = SkillManifest(id: "power", title: "Power", description: "Delayed power actions", parameters: [
            SkillParameter(name: "action", type: .choice, values: ["sleep", "restart"]),
            SkillParameter(name: "minutes", type: .integer, default: .integer(10))
        ], summaryTemplate: "{action} in {minutes} minutes", examples: ["sleep my Mac in 20 minutes"])
        let menu = MentionCompletion(power, known: [:])
        for request in ["sleep my Mac", "sleep my Mac in 20 minutes", "restart in an hour"] {
            #expect(menu.match(request) == power.inlineMatch(for: request, topicRequired: false))
        }
    }

    @Test func choicesWithoutAPanel() throws {
        var delay = SkillParameter(name: "seconds", type: .integer, default: .integer(0), min: 0, max: 60)
        delay.suggestions = [.integer(5), .integer(10)]
        let snap = SkillManifest(id: "snap", title: "Screenshot", description: "Take a screenshot", parameters: [
            SkillParameter(name: "target", type: .choice, values: ["screen", "window", "selection"]), delay
        ], summaryTemplate: "Capture the {target} in {seconds} seconds")
        let menu = MentionCompletion(snap, known: [:])
        #expect(menu.suggestions(for: "", match: nil).map(\.title) == ["screen", "window", "selection"])
        #expect(menu.suggestions(for: "w", match: nil).map(\.title) == ["window"])
        let offers = menu.suggestions(for: "window", match: menu.match("window"))
        #expect(offers.map(\.request) == ["window 5 seconds", "window 10 seconds"])
        #expect(menu.match("window 5 seconds")?.arguments == ["target": .string("window"), "seconds": .integer(5)])
        #expect(menu.match("screen window") == nil)
    }
}

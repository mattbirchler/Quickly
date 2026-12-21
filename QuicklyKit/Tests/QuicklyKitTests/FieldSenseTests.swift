import Foundation
import Testing
@testable import QuicklyKit

@Suite struct FieldSenseTests {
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

    private func text(_ span: InlineSpan, in request: String) -> String {
        (request as NSString).substring(with: NSRange(location: span.location, length: span.length))
    }

    @Test func finishesAName() {
        #expect(FieldSense.completion(of: "saf", with: "Safari") == "ari")
        #expect(FieldSense.completion(of: "Visual s", with: "Visual Studio Code") == "tudio Code")
        #expect(FieldSense.completion(of: "safari", with: "Safari") == nil)
        #expect(FieldSense.completion(of: "vsc", with: "Visual Studio Code") == nil)
        #expect(FieldSense.completion(of: "", with: "Safari") == nil)
    }

    @Test func knowsWhereEachValueWasSaid() {
        let request = "Sleep my mac in 20 minutes, please"
        let spans = power.inlineMatch(for: request)?.spans ?? []
        #expect(spans.map(\.parameter) == ["action", "minutes"])
        #expect(spans.map { text($0, in: request) } == ["Sleep", "20 minutes"])
        let spoken = "shut down in an hour and a half"
        #expect((power.inlineMatch(for: spoken)?.spans ?? []).map { text($0, in: spoken) } == ["shut down", "an hour and a half"])
    }

    @Test func offersTheAmountThatWasLeftOut() {
        #expect(power.amountOffer(for: "sleep my mac", stated: ["action": .string("sleep")]) == " in 10 minutes")
        #expect(power.amountOffer(for: "sleep my mac ", stated: ["action": .string("sleep")], lastRun: ["minutes": .integer(20)]) == "in 20 minutes")
        #expect(power.amountOffer(for: "", stated: [:], topicRequired: false) == "in 10 minutes")
        #expect(power.amountOffer(for: "restart", stated: ["action": .string("restart")], lastRun: ["minutes": .integer(1)]) == " in 1 minute")
        #expect(volume.amountOffer(for: "volume", stated: [:]) == " to 50")
        // A last value the skill no longer takes is passed over.
        #expect(volume.amountOffer(for: "volume", stated: [:], lastRun: ["level": .integer(300)]) == " to 50")
    }

    @Test func offersNothingWhenThereIsNothingToAdd() {
        #expect(power.amountOffer(for: "sleep in 20 minutes", stated: ["action": .string("sleep"), "minutes": .integer(20)]) == nil)
        #expect(power.amountOffer(for: "sleep in 2", stated: ["action": .string("sleep")]) == nil)
        #expect(volume.amountOffer(for: "brightness", stated: [:]) == nil)
        #expect(volume.amountOffer(for: "", stated: [:]) == nil)
    }

    @Test func movesANumber() throws {
        let request = "sleep my mac in 20 minutes"
        let span = try #require(power.inlineMatch(for: request)?.spans.last)
        let up = try #require(power.step(request, span, by: 1))
        #expect(up.request == "sleep my mac in 21 minutes")
        #expect(text(up.span, in: up.request) == "21 minutes")
        #expect(power.step(request, span, by: -10)?.request == "sleep my mac in 10 minutes")
        #expect(power.step("sleep in 2 minutes", InlineSpan(parameter: "minutes", location: 9, length: 9), by: -1)?.request == "sleep in 1 minute")
        #expect(power.step("sleep in 1 minute", InlineSpan(parameter: "minutes", location: 9, length: 8), by: 1)?.request == "sleep in 2 minutes")
    }

    @Test func stopsAtTheEndsOfARange() throws {
        let top = try #require(volume.inlineMatch(for: "volume 100")?.spans.first)
        #expect(volume.step("volume 100", top, by: 1) == nil)
        #expect(volume.step("volume 100", top, by: -1)?.request == "volume 99")
        let bottom = try #require(volume.inlineMatch(for: "volume 0")?.spans.first)
        #expect(volume.step("volume 0", bottom, by: -1) == nil)
    }

    @Test func saysSpokenAmountsAsNumbers() throws {
        let request = "sleep my mac in an hour and a half"
        let span = try #require(power.inlineMatch(for: request)?.spans.last)
        #expect(power.step(request, span, by: 1)?.request == "sleep my mac in 91 minutes")
        let words = "set the volume to forty"
        let level = try #require(volume.inlineMatch(for: words)?.spans.first)
        #expect(volume.step(words, level, by: -1)?.request == "set the volume to 39")
    }

    @Test func movesThroughChoices() throws {
        let request = "Sleep my mac in 20 minutes"
        let span = try #require(power.inlineMatch(for: request)?.spans.first)
        let back = try #require(power.step(request, span, by: -1))
        #expect(back.request == "Restart my mac in 20 minutes")
        let on = try #require(power.step(request, span, by: 1))
        #expect(on.request == "Shut down my mac in 20 minutes")
        #expect(text(on.span, in: on.request) == "Shut down")
    }
}

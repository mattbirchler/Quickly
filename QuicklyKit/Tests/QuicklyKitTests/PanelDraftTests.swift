import Foundation
import Testing
@testable import QuicklyKit

@Suite struct PanelDraftTests {
    private func render(_ draft: PanelDraft) throws -> Skill {
        try draft.skill(id: "example", folder: FileManager.default.temporaryDirectory)
    }

    @Test func naturalRequestsSeedControls() {
        let timer = PanelDraft(request: "Make a large blue ten minute timer called Laundry.")
        #expect(timer.kind == .timer)
        #expect(timer.title == "Laundry")
        #expect(timer.amount == 10)
        #expect(timer.large)
        #expect(PanelDraft(request: "Make a 4-minute tea timer").amount == 4)
        #expect(PanelDraft(request: "Timer by five").amount == 25)
        #expect(timer.accent == .blue)
        #expect(PanelDraft(request: "Give me a counter that counts by five").amount == 5)
        #expect(PanelDraft(request: "Show a chart of downloads for the last 30 days?").amount == 30)
        for verb in ["show", "make"] {
            #expect(PanelDraft.suggestion(for: "Can you \(verb) me a widget for downloads?") == .metric)
        }
        #expect(PanelDraft.suggestion(for: "How do I make a widget?") == nil)
        #expect(PanelDraft.suggestion(for: "Show my email") == nil)
    }

    @Test func fixedAndVariableRuns() throws {
        var draft = PanelDraft(.timer)
        let panel = try render(draft)
        #expect(panel.manifest.isPanel)
        #expect(panel.manifest.problems().isEmpty)
        #expect(try panel.manifest.validate([:]).get() == ["minutes": .integer(25)])
        let seven = try #require(panel.manifest.inlineMatch(for: "Focus timer seven minutes"))
        #expect(seven.arguments == ["minutes": .integer(7)])
        #expect(panel.manifest.summary(for: seven.arguments).contains("7 min"))
        #expect(PanelDraft.read(panel)?.amount == 25)
        draft.adjustable = false
        let fixed = try render(draft)
        #expect(fixed.manifest.parameters.isEmpty)
        #expect(throws: ArgumentProblems.self) { try fixed.manifest.validate(seven.arguments).get() }
        draft.amount = 0
        #expect(throws: APIProblem.self) { try render(draft) }
    }

    @Test func editsChangeOnlySpecifiedFields() throws {
        var draft = PanelDraft(.metric)
        draft.title = "Podcast stats"
        draft.numbers = "987654, 3"
        draft.trend = false
        draft.accent = .blue
        let request = try draft.editRequest("Show the last month as a trend")
        #expect(!request.prompt.contains("987654"))
        #expect(request.extraArguments.isEmpty)
        func patch(_ text: String) throws -> PanelDraft {
            try draft.applying(JSONDecoder().decode(PanelDraft.Change.self, from: Data(text.utf8)))
        }
        let result = try patch(#"{"amount":30,"trend":true,"connection":"Other","path":"/items"}"#)
        var expected = draft
        expected.amount = 30
        expected.trend = true
        #expect(result == expected)
        #expect(throws: APIProblem.self) { try patch(#"{"amount":999}"#) }
        #expect(throws: APIProblem.self) { try patch(#"{"issue":"Can’t do that."}"#) }
    }

    @Test func connectedMetricsDeclareOnlyOneRead() throws {
        var draft = PanelDraft(.metric)
        draft.connection = "Podcasts"
        draft.path = "/stats?days={days}"
        draft.field = "data.series"
        draft.numbers = "123456"
        let panel = try render(draft)
        let request = try #require(panel.manifest.requests?.first)
        #expect(request.method == .GET)
        #expect(try request.resolve(["days": .integer(7)]) == "/stats?days=7")
        #expect(panel.manifest.network == nil)
        #expect(panel.panelScript == nil)
        #expect(PanelDraft.read(panel)?.numbers == "")
        #expect(!panel.script.contains("123456"))
        for path in ["https://example.org/", "//example.org", "/../", "/stats?token={key}"] {
            draft.path = path
            #expect(throws: APIProblem.self) { try render(draft) }
        }
        draft.connection = ""
        draft.numbers = "4, NaN"
        #expect(throws: APIProblem.self) { try render(draft) }
    }

    @Test func savedDefinitionRoundTripsAndRejectsModifiedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SkillStore(root: root)
        var draft = PanelDraft(.counter)
        draft.title = "</script><script>alert(1)</script>"
        let skill = try render(draft)
        #expect(!skill.script.contains(draft.title))
        try store.save(skill)
        var loaded = try #require(store.skill(id: skill.id))
        #expect(PanelDraft.read(loaded) == draft)
        let duplicate = try store.duplicate(id: skill.id)
        #expect(PanelDraft.read(duplicate)?.title == duplicate.manifest.title)
        loaded.script += "changed"
        #expect(PanelDraft.read(loaded) == nil)
        loaded.script = skill.script
        loaded.extras["run.zsh"] = Data()
        #expect(PanelDraft.read(loaded) == nil)
    }
}

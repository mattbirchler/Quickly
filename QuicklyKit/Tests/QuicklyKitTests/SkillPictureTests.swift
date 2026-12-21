import Testing
import QuicklyKit

struct SkillPictureTests {
    private func picture(_ parameters: [SkillParameter], runner: SkillManifest.Runner = .zsh, countdown: Double? = nil, isDark: Bool? = nil) -> SkillPicture {
        SkillPicture(manifest: SkillManifest(id: "x", title: "X", description: "X", runner: runner, parameters: parameters, summaryTemplate: "X"),
                     countdown: countdown, isDark: isDark)
    }

    @Test func whatASkillAsksForDecidesItsPicture() {
        #expect(picture([]) == .button)
        #expect(picture([], runner: .panel) == .window)
        #expect(picture([.init(name: "note", type: .string)]) == .words)
        #expect(picture([.init(name: "loud", type: .boolean, default: .boolean(true))]) == .toggle(on: true))
        #expect(picture([.init(name: "level", type: .integer, default: .integer(30), min: 0, max: 100)]) == .levels(filled: 3, of: 10))
        #expect(picture([.init(name: "action", type: .choice, default: .string("restart"), values: ["sleep", "restart", "shutdown"])])
                == .choices(count: 3, selected: 1))
    }

    @Test func timeIsADialOutOfAnHour() {
        #expect(picture([.init(name: "wait", type: .duration, default: .integer(1200))]) == .dial(filled: 1.0 / 3))
        #expect(picture([.init(name: "minutes", type: .integer, default: .integer(15))]) == .dial(filled: 0.25))
        #expect(picture([.init(name: "hours", type: .integer, default: .integer(3))]) == .dial(filled: 1))
        // A plain count isn't a time.
        #expect(picture([.init(name: "days", type: .integer, default: .integer(30))]) == .words)
    }

    @Test func timeComesBeforeAChoiceWhereverItSits() {
        #expect(picture([.init(name: "action", type: .choice, values: ["sleep", "restart"]),
                         .init(name: "minutes", type: .integer, default: .integer(30))]) == .dial(filled: 0.5))
    }

    @Test func aRunThatIsWaitingShowsWhatIsLeft() {
        #expect(picture([.init(name: "note", type: .string)], countdown: 0.4) == .dial(filled: 0.4))
        #expect(picture([], countdown: -0.2) == .dial(filled: 0))
    }

    @Test func darkOrLightShowsWhatTheMacIsNow() {
        let mode = SkillParameter(name: "mode", type: .choice, default: .string("toggle"), values: ["toggle", "dark", "light"])
        #expect(picture([mode]) == .choices(count: 3, selected: 0))
        #expect(picture([mode], isDark: true) == .choices(count: 3, selected: 1))
        #expect(picture([mode], isDark: false) == .choices(count: 3, selected: 2))
    }

    @Test func manyChoicesShowFiveAndAdvancedInputsAreIgnored() {
        let many = SkillParameter(name: "city", type: .choice, default: .string("g"), values: ["a", "b", "c", "d", "e", "f", "g"])
        #expect(picture([many]) == .choices(count: 5, selected: nil))
        var hidden = SkillParameter(name: "minutes", type: .integer)
        hidden.advanced = true
        #expect(picture([hidden]) == .button)
    }
}

import Testing
@testable import QuicklyKit

@Suite struct SkillInvocationTests {
    private var appearance: SkillManifest {
        let mode = SkillParameter(name: "mode", type: .choice, default: .string("toggle"),
                                  values: ["toggle", "dark", "light"],
                                  labels: ["toggle": "Toggle dark and light mode", "dark": "Switch to dark mode",
                                           "light": "Switch to light mode"])
        return SkillManifest(id: "appearance", title: "Toggle dark and light mode", description: "Change appearance",
                             parameters: [mode], summaryTemplate: "{mode} on this Mac",
                             examples: ["toggle dark mode", "switch between light and dark", "turn on dark mode",
                                        "go to light mode", "make my mac dark"], risk: .medium)
    }

    @Test func savedPhrasesPreserveTheRequestedChoice() throws {
        let skill = appearance
        for (phrase, mode) in [("toggle dark mode", "toggle"), ("Switch between light and dark.", "toggle"),
                               ("turn on dark mode", "dark"), ("Go to light mode!", "light"), ("make my MAC dark", "dark"),
                               ("switch to light mode", "light"), ("Switch to dark mode on this Mac", "dark")] {
            for selected in [true, false] {
                #expect(skill.directArguments(for: phrase, selected: selected) == ["mode": .string(mode)])
            }
        }
    }

    @Test func directSelectionCanUseDefaultsButGuessesCannot() {
        let skill = appearance
        #expect(skill.directArguments(for: "", selected: true) == [:])
        #expect(skill.directArguments(for: "togg", selected: true) == [:])
        #expect(skill.directArguments(for: "togg", selected: false) == nil)
        #expect(skill.directArguments(for: "light mode", selected: true) == ["mode": .string("light")])
        #expect(skill.directArguments(for: "toggle dark mode?", selected: true) == nil)
        #expect(skill.directArguments(for: "dark and light", selected: true) == nil)
        #expect(skill.directArguments(for: "turn off dark mode", selected: true) == nil)
        #expect(skill.directArguments(for: "toggle dark mode tomorrow", selected: true) == nil)
    }

    @Test func bareChoicesAndUnspecifiedInputsNeedMoreInformation() {
        var skill = appearance
        skill.parameters[0].labels = nil
        skill.summaryTemplate = "{mode}"
        #expect(skill.directArguments(for: "dark", selected: false) == nil)
        #expect(skill.directArguments(for: "dark", selected: true) == ["mode": .string("dark")])
        skill.parameters[0].default = nil
        #expect(skill.automaticArguments([:], remembered: [:], risk: .medium, confidence: 1, direct: true) == nil)
    }

    @Test func defaultOrRememberedValueFillsInAnOmittedControl() {
        var skill = appearance
        let remembered = ["mode": "dark"]
        #expect(skill.automaticArguments([:], remembered: remembered, risk: .medium, confidence: 1, direct: true) ==
                ["mode": .string("toggle")])
        skill.parameters[0].remember = true
        #expect(skill.automaticArguments([:], remembered: remembered, risk: .medium, confidence: 0.95, direct: false) ==
                ["mode": .string("dark")])
        #expect(skill.automaticArguments(["mode": .string("light")], remembered: remembered, risk: .medium,
                                         confidence: 1, direct: true) == ["mode": .string("light")])
    }

    @Test func unsafeOrIncompleteRequestsStillNeedReview() {
        var skill = appearance
        #expect(skill.automaticArguments([:], remembered: [:], risk: .medium, confidence: 0.7, direct: false) == nil)
        #expect(skill.automaticArguments([:], remembered: [:], risk: .high, confidence: 1, direct: true) == nil)
        #expect(skill.automaticArguments([:], remembered: [:], risk: .high, confidence: 1, direct: false) == nil)
        #expect(skill.automaticArguments(["mode": .string("invalid")], remembered: [:], risk: .medium,
                                         confidence: 1, direct: true) == nil)
        skill.parameters.append(SkillParameter(name: "target", type: .string, required: true))
        #expect(skill.automaticArguments([:], remembered: [:], risk: .low, confidence: 1, direct: true) == nil)
        skill.parameters[1].context = .selection
        #expect(skill.automaticArguments(["target": .string("a")], remembered: [:], risk: .low,
                                         confidence: 1, direct: true) == nil)
    }
}

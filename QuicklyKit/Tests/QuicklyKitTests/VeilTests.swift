import Foundation
import Testing
import QuicklyKit

@Suite struct VeilTests {
    @Test func promptsVisitEveryPhraseOnceBeforeRepeating() {
        var prompts = LauncherPrompts()
        let phrases = Set(LauncherPrompts.phrases)
        #expect(phrases.count == LauncherPrompts.phrases.count)
        #expect(phrases.isSuperset(of: ["what do you need?", "find something", "looking for…", "search", "get this done"]))
        for _ in 0..<20 {
            var remaining = phrases
            for _ in phrases {
                let previous = prompts.current
                prompts.advance()
                #expect(prompts.current != previous)
                #expect(remaining.remove(prompts.current) != nil)
            }
            #expect(remaining.isEmpty)
        }
    }

    @Test func freshHomeHasOneRowOfRecentAppsAndNoInventedPins() throws {
        let home = LauncherHome.veil
        #expect(home.sections.filter(\.enabled).map(\.id) == [.recent, .pinned])
        #expect(home.pins.isEmpty)
        let apps = (1...9).map { "app:\($0)" }
        let groups = home.groups(available: Set(apps), rankings: [.recent: apps])
        #expect(groups.count == 1)
        let recent = try #require(groups.first)
        #expect(recent.section.columnCount == 7)
        #expect(recent.ids == Array(apps.prefix(7)))
    }

    @Test func customSectionsAndPinsSurviveCardStyleRoundTrip() throws {
        var home = LauncherHome()
        home.sections[1].enabled = false
        home.sections[0].choose(.buttons)
        home.pins = ["skill:timer", "app:notes", "skill:appearance"]
        var restored = try JSONDecoder().decode(LauncherHome.self, from: JSONEncoder().encode(home))
        restored.normalize()
        #expect(restored == home)
        #expect(restored.sections[0].presentation == .buttons)
        restored.sections[0].choose(.cards)
        let cards = try JSONDecoder().decode(LauncherHome.self, from: JSONEncoder().encode(restored))
        #expect(cards.sections[0].columnCount == 3)
        #expect(cards.sections.filter(\.enabled).map(\.id) == [.pinned])
        #expect(cards.groups(available: Set(home.pins), rankings: [:]).first?.ids == home.pins)
    }
}

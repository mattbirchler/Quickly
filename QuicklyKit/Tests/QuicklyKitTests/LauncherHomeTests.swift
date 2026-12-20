import Foundation
import Testing
@testable import QuicklyKit

@Suite struct LauncherHomeTests {
    private let a = SearchItem(id: "app:a", kind: .app, title: "A", url: URL(fileURLWithPath: "/A.app"))
    private let b = SearchItem(id: "app:b", kind: .app, title: "B", url: URL(fileURLWithPath: "/B.app"))
    private let c = SearchItem(id: "app:c", kind: .app, title: "C", url: URL(fileURLWithPath: "/C.app"))
    private let start = Date(timeIntervalSince1970: 1_000)

    @Test func ranksByLaunchTimeCountAndAdditionIndependently() {
        var history = Frecency()
        let pane = SearchItem(id: "settings:display", kind: .settingsPane, title: "Display", url: a.url)
        history.recordPick(a.id, query: "a", now: start)
        history.recordPick(a.id, query: "", now: start.addingTimeInterval(1))
        history.recordPick(b.id, query: "b", now: start.addingTimeInterval(500 * 86400))
        history.recordPick(pane.id, query: "display")
        history.recordPick("app:deleted", query: "")
        let rankings = LauncherHome.rankings(apps: [a, b, c, pane], history: history,
                                              added: [c.id: start.addingTimeInterval(2), a.id: start])
        #expect(rankings[.recent] == [b.id, a.id])
        #expect(rankings[.frequent] == [a.id, b.id])
        #expect(rankings[.installed] == [c.id, a.id])
    }

    @Test func oldHistoryKeepsSearchWeightsAndLearnsExactCounts() throws {
        let data = Data(#"{"items":{"app:a":{"weight":2.3,"at":1234}},"queries":{}}"#.utf8)
        var old = try JSONDecoder().decode(Frecency.self, from: data)
        #expect(old.items[a.id]?.weight == 2.3)
        old.recordPick(a.id, query: "", now: start)
        #expect(old.items[a.id]?.count == 2)
        #expect(try JSONDecoder().decode(Frecency.self, from: JSONEncoder().encode(old)) == old)
    }

    @Test func runningProcessesAreCountedOnceAcrossRestarts() throws {
        var history = Frecency()
        let first = history.recordLaunch(a.id, at: start)
        #expect(first)
        var loaded = try JSONDecoder().decode(Frecency.self, from: JSONEncoder().encode(history))
        let duplicate = loaded.recordLaunch(a.id, at: start)
        let older = loaded.recordLaunch(a.id, at: start.addingTimeInterval(-50))
        let newer = loaded.recordLaunch(a.id, at: start.addingTimeInterval(100))
        #expect(!duplicate)
        #expect(!older)
        #expect(newer)
        #expect(loaded.items[a.id]?.count == 2)
        #expect(loaded.queries.isEmpty)
    }

    @Test func pinsReserveTheirPlaceAndOtherGroupsBackfill() {
        var layout = LauncherHome()
        layout.togglePin("skill:timer")
        layout.togglePin("skill:removed")
        layout.togglePin(b.id)
        layout.sections.swapAt(0, 1)
        layout.sections[0].limit = 1
        layout.sections[2].enabled = true
        layout.sections[3].enabled = true
        let groups = layout.groups(available: [a.id, b.id, c.id, "skill:timer"],
                                   rankings: [.recent: [b.id, a.id, c.id], .frequent: [a.id, b.id, c.id], .installed: [c.id]])
        #expect(groups.map(\.section.id) == [.recent, .pinned, .frequent])
        #expect(groups.map(\.ids) == [[a.id], ["skill:timer", b.id], [c.id]])
        layout.sections[1].enabled = false
        #expect(layout.groups(available: [b.id], rankings: [.recent: [b.id]]).first?.ids == [b.id])
    }

    @Test func searchOnlyAndUnpinKeepSectionPreferences() throws {
        var layout = LauncherHome()
        layout.sections[0].list = true
        layout.sections[1].limit = 3
        layout.togglePin("skill:timer")
        layout.enabled = false
        #expect(layout.groups(available: ["skill:timer", a.id], rankings: [.recent: [a.id]]).isEmpty)
        let saved = try JSONEncoder().encode(layout)
        var restored = try JSONDecoder().decode(LauncherHome.self, from: saved)
        restored.normalize()
        #expect(restored == layout)
        restored.togglePin(a.id)
        #expect(restored.enabled)
        #expect(restored.pins == ["skill:timer", a.id])
        restored.togglePin("skill:timer")
        #expect(restored.pins == [a.id])
        #expect(restored.sections == layout.sections)
    }

    @Test func normalizesDuplicateOrMissingSectionsAndLimits() {
        var layout = LauncherHome()
        layout.sections = [.init(.installed), .init(.recent), .init(.installed)]
        layout.sections[0].limit = 99
        layout.sections[1].limit = -1
        layout.pins = [b.id, b.id, a.id]
        layout.normalize()
        #expect(layout.sections.map(\.id) == [.installed, .recent, .pinned, .frequent, .running, .skills, .files, .events, .sites, .widgets])
        #expect(layout.sections.prefix(4).map(\.limit) == [24, 1, 6, 6])
        #expect(layout.pins == [b.id, a.id])
    }
}

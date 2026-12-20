import Foundation
import SQLite3
import Testing
@testable import QuicklyKit

@Suite struct SmartHomeTests {
    @Test func upgradesLegacyPreferencesAndClampsAppearance() throws {
        let old = #"{"enabled":true,"sections":[{"id":"pinned","enabled":true,"limit":6,"list":true},{"id":"recent","enabled":true,"limit":4,"list":false}],"pins":["skill:tea"]}"#
        var layout = try JSONDecoder().decode(LauncherHome.self, from: Data(old.utf8))
        layout.normalize()
        #expect(layout.pins == ["skill:tea"])
        #expect(layout.sections[0].presentation == .compact)
        #expect(layout.sections[1].presentation == .grid)
        #expect(layout.sections[1].limit == 4)
        #expect(layout.sections.allSatisfy { !$0.isFeed || !$0.enabled })
        for style in LauncherHome.Style.allCases {
            var field = layout.sections[0]
            field.choose(style)
            #expect(field.presentation == style)
            #expect(field.columnCount == style.defaultColumns)
            field.columns = 1000
            field.spacing = -12
            field.iconSize = 0
            #expect(field.columnCount == style.maxColumns)
            #expect(field.gap == 0)
            #expect(field.size == 18)
        }
    }

    @Test func hiddenItemsNeverAppearInPinsOrOtherSections() {
        var layout = LauncherHome()
        layout.pins = ["app:a", "skill:k"]
        layout.sections[1].limit = 1
        let groups = layout.groups(available: ["app:a", "skill:k", "app:b", "app:c"], rankings: [.recent: ["app:a", "app:b", "app:c"]],
                                   hidden: ["app:a", "app:b", "skill:k"])
        #expect(groups.map(\.ids) == [["app:c"]])
    }

    @Test func resolveRulePrecedenceAndFallback() throws {
        var design = HomeProfile(name: "Design", layout: .init())
        design.application = "com.example.Design"
        design.display = "external"
        design.hours = .init(start: 23 * 60, end: 6 * 60)
        var other = HomeProfile(name: "Alt", layout: .init())
        other.display = "external"
        let focus = HomeProfile(name: "Work", layout: .init())
        var profiles = [design, other, focus]
        func match(_ minute: Int, app: String? = "com.example.Design", display: Bool = true, forced: UUID? = nil) -> UUID? {
            HomeProfile.resolve(profiles, focus: forced, app: app, displays: display ? ["external"] : [], minute: minute)
        }
        #expect(match(1380) == design.id)
        #expect(match(359) == design.id)
        #expect(match(360) == other.id)
        #expect(match(60, app: nil) == other.id)
        #expect(match(60, display: false) == nil)
        #expect(match(60, forced: focus.id) == focus.id)
        profiles[2].enabled = false
        #expect(match(60, forced: focus.id) == design.id)
        profiles.swapAt(0, 1)
        #expect(match(60) == other.id)
        #expect(try JSONDecoder().decode([HomeProfile].self, from: JSONEncoder().encode(profiles)) == profiles)
    }

    @Test func recentDocumentsRespectExtensionsTimeAndDirectoryBoundary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        for (offset, name) in ["ignore.txt", "notes.MD", ".hidden.md", "deck.pdf", "old.md"].enumerated() {
            let url = root.appendingPathComponent(name)
            try Data().write(to: url)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-Double(offset) * 20000)], ofItemAtPath: url.path)
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.md"), withDestinationURL: root.appendingPathComponent("notes.MD"))
        let docs = try HomeDocument.recent(in: root, extensions: ".md, PDF", days: 1, now: now.addingTimeInterval(10000))
        #expect(docs.map { URL(fileURLWithPath: $0.path).lastPathComponent } == ["notes.MD", "deck.pdf"])
    }

    @Test func readsHistoryLocallyAndFiltersDuplicatesAndNonWebLinks() throws {
        for query in [
            "CREATE TABLE urls(url, title, last_visit_time, hidden); INSERT INTO urls SELECT url,title,t,0 FROM sample",
            "CREATE TABLE moz_places(url, title, last_visit_date, hidden); INSERT INTO moz_places SELECT url,title,t,0 FROM sample",
            "CREATE TABLE history_items(id,url); CREATE TABLE history_visits(history_item,title,visit_time); INSERT INTO history_items SELECT t,url FROM sample; INSERT INTO history_visits SELECT t,title,t FROM sample"
        ] {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: path) }
            var db: OpaquePointer?
            #expect(sqlite3_open(path.path, &db) == SQLITE_OK)
            let sql = """
            CREATE TABLE sample(url,title,t);
            INSERT INTO sample VALUES('https://example.org/a','Old',1),('https://example.org/b','New',2),
                ('file:///private/test','Never',3),('https://a:b@example.net','Private',4),('http://example.com',NULL,5);
            """ + query
            #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            sqlite3_close(db)
            let sites = try HomeWebsite.recent(in: path)
            #expect(sites.map(\.title) == ["example.com", "New"])
        }
    }
}

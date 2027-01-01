import Foundation
import Testing
@testable import QuicklyKit

struct HistoryAndArchiveTests {
    @Test func copiedAnswersAreKeptNewestFirst() {
        var history = CalculationHistory()
        history.record(question: "2+2", display: "2+2 = 4", copyable: "4")
        history.record(question: "5 km in mi", display: "5 km = 3.107 mi", copyable: "3.107")
        history.record(question: " 2+2 ", display: "2+2 = 4", copyable: "4")
        #expect(history.entries.map(\.question) == ["2+2", "5 km in mi"])
        history.record(question: "calc history", display: "x", copyable: "x")
        history.record(question: "", display: "x", copyable: "x")
        #expect(history.entries.count == 2)
        #expect(history.search("km", limit: 9).map(\.copyable) == ["3.107"])
        #expect(history.search("3.107", limit: 9).count == 1)
        #expect(history.search("", limit: 1).count == 1)
        for n in 0..<80 { history.record(question: "\(n)+1", display: "\(n + 1)", copyable: "\(n + 1)") }
        #expect(history.entries.count == CalculationHistory.limit && history.entries.first?.question == "79+1")
    }

    @Test func theListIsAskedForByName() {
        #expect(CalculationHistory.wanted("calc history") == "")
        #expect(CalculationHistory.wanted("Calculator  History tip") == "tip")
        #expect(CalculationHistory.wanted("calculations") == "")
        #expect(CalculationHistory.wanted("calculator") == nil)
        #expect(CalculationHistory.wanted("calc historyx") == nil)
        #expect(CalculationHistory.isOffered(for: "calc"))
        #expect(CalculationHistory.isOffered(for: "calculator his"))
        #expect(!CalculationHistory.isOffered(for: "cal"))
        #expect(!CalculationHistory.isOffered(for: "calc history"))
        #expect(!CalculationHistory.isOffered(for: "calendar"))
    }

    @Test func settingsTravelAndNothingElseDoes() throws {
        let name = "quickly-archive-" + UUID().uuidString
        let old = try #require(UserDefaults(suiteName: name + "-a")), new = try #require(UserDefaults(suiteName: name + "-b"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let from = folder.appendingPathComponent("from"), to = folder.appendingPathComponent("to")
        try FileManager.default.createDirectory(at: from, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            old.removePersistentDomain(forName: name + "-a")
            new.removePersistentDomain(forName: name + "-b")
        }
        let links = [Fallback(title: "Birchtree", template: "https://birchtree.me", keyword: "bt")]
        old.set(try JSONEncoder().encode(links), forKey: "fallbacks")
        old.set("Dark", forKey: "quicklyAppearance")
        old.set(false, forKey: "recordMisses")
        old.set(["secret search"], forKey: "launcherQueryHistory")
        old.set(Data("keys".utf8), forKey: "apiConnections")
        try JSONEncoder().encode([Snippet(name: "Sig", keyword: "sig", text: "Matt")]).write(to: from.appendingPathComponent("snippets.json"))
        try Data("[]".utf8).write(to: from.appendingPathComponent("trusted.json"))
        try Data("not json".utf8).write(to: from.appendingPathComponent("aliases.json"))

        let archive = SettingsArchive(defaults: old, folder: from)
        #expect(Set(archive.defaults.keys) == ["fallbacks", "quicklyAppearance", "recordMisses"])
        #expect(Set(archive.files.keys) == ["snippets.json"])
        let text = String(decoding: try archive.encoded(), as: UTF8.self)
        #expect(!text.contains("secret") && !text.contains("trusted"))

        let read = try SettingsArchive(data: try archive.encoded())
        #expect(read.counts.snippets == 1 && read.counts.links == 1)
        try read.apply(to: new, folder: to)
        #expect(new.string(forKey: "quicklyAppearance") == "Dark")
        #expect(new.object(forKey: "recordMisses") as? Bool == false)
        #expect(new.data(forKey: "fallbacks").flatMap { try? JSONDecoder().decode([Fallback].self, from: $0) } == links)
        #expect(new.object(forKey: "launcherQueryHistory") == nil)
        let snippets = try JSONDecoder().decode([Snippet].self, from: Data(contentsOf: to.appendingPathComponent("snippets.json")))
        #expect(snippets.map(\.name) == ["Sig"])
    }

    @Test func aFileFromElsewhereCantSetAnythingItLikes() throws {
        #expect(throws: SettingsArchive.Problem.notSettings) { try SettingsArchive(data: Data("{}".utf8)) }
        #expect(throws: SettingsArchive.Problem.notSettings) { try SettingsArchive(data: Data("hello".utf8)) }
        #expect(throws: SettingsArchive.Problem.tooLarge) { try SettingsArchive(data: Data(count: SettingsArchive.largest + 1)) }
        let plist = try PropertyListSerialization.data(fromPropertyList: [true], format: .binary, options: 0).base64EncodedString()
        let json = Data("[]".utf8).base64EncodedString()
        func file(format: Int) -> Data {
            Data("""
            {"format":\(format),"made":"2027-01-01T00:00:00Z",
             "defaults":{"recordUsage":"\(plist)","apiConnections":"\(plist)","NSQuitAlwaysKeepsWindows":"\(plist)","emojiTone":"bm90IGEgcGxpc3Q="},
             "files":{"snippets.json":"\(json)","trusted.json":"\(json)","../../evil.json":"\(json)","aliases.json":"bm90IGpzb24="}}
            """.utf8)
        }
        let read = try SettingsArchive(data: file(format: 1))
        #expect(Set(read.defaults.keys) == ["recordUsage"])
        #expect(Set(read.files.keys) == ["snippets.json"])
        #expect(throws: SettingsArchive.Problem.newer) { try SettingsArchive(data: file(format: 2)) }
    }
}

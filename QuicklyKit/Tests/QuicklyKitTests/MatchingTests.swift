import Foundation
import Testing
@testable import QuicklyKit

private func app(_ title: String, aliases: [String] = []) -> SearchItem {
    var all = aliases
    if let acronym = AppScanner.acronym(of: title) { all.append(acronym) }
    return SearchItem(id: "app:" + title, kind: .app, title: title,
                      url: URL(fileURLWithPath: "/Applications/\(title).app"), aliases: all)
}

private func index(_ titles: [String]) -> SearchIndex {
    let index = SearchIndex()
    index.replace(with: titles.map { app($0) })
    return index
}

private let library = [
    "Safari", "System Settings", "Slack", "Stocks", "Shortcuts", "Visual Studio Code", "Xcode", "Terminal",
    "TextEdit", "Notes", "Stickies", "Final Cut Pro", "Finder", "FaceTime", "Font Book", "Messages", "Mail",
    "Maps", "Music", "Calendar", "Calculator", "Activity Monitor", "App Store", "Disk Utility", "Ghostty",
]

@Suite struct FuzzyMatcherTests {
    let matcher = FuzzyMatcher()

    @Test func requiresEveryCharacterInOrder() {
        #expect(matcher.score(FuzzyMatcher.fold("saf"), in: SearchKey("Safari")) != nil)
        #expect(matcher.score(FuzzyMatcher.fold("fas"), in: SearchKey("Safari")) == nil)
        #expect(matcher.score(FuzzyMatcher.fold("safarii"), in: SearchKey("Safari")) == nil)
    }

    @Test func prefixBeatsMiddle() throws {
        let prefix = try #require(matcher.score(FuzzyMatcher.fold("not"), in: SearchKey("Notes")))
        let middle = try #require(matcher.score(FuzzyMatcher.fold("not"), in: SearchKey("Keynote")))
        #expect(prefix > middle)
    }

    @Test func wordStartsBeatScatteredLetters() throws {
        let initials = try #require(matcher.score(FuzzyMatcher.fold("fcp"), in: SearchKey("Final Cut Pro")))
        let scattered = try #require(matcher.score(FuzzyMatcher.fold("fcp"), in: SearchKey("Surface Capture")))
        #expect(initials > scattered)
    }

    @Test func findsTheBestAlignmentNotTheFirst() {
        // The first "s" is in "Visual"; the best match starts at "Studio".
        #expect(matcher.positions(FuzzyMatcher.fold("stu"), in: SearchKey("Visual Studio Code")) == [7, 8, 9])
    }

    @Test func positionsFollowWordStarts() {
        #expect(matcher.positions(FuzzyMatcher.fold("vsc"), in: SearchKey("Visual Studio Code")) == [0, 7, 14])
    }

    @Test func ignoresCaseAndAccents() {
        #expect(matcher.score(FuzzyMatcher.fold("POKEMON"), in: SearchKey("Pokémon")) != nil)
        #expect(matcher.score(FuzzyMatcher.fold("café"), in: SearchKey("Cafe")) != nil)
    }

    @Test func camelCaseCountsAsAWordStart() throws {
        let camel = try #require(matcher.score(FuzzyMatcher.fold("ft"), in: SearchKey("FaceTime")))
        let flat = try #require(matcher.score(FuzzyMatcher.fold("ft"), in: SearchKey("Facetime")))
        #expect(camel > flat)
    }
}

@Suite struct SearchIndexTests {
    @Test func safFindsSafari() {
        #expect(index(library).search("saf").first?.item.title == "Safari")
    }

    @Test func vscFindsVisualStudioCode() {
        #expect(index(library).search("vsc").first?.item.title == "Visual Studio Code")
    }

    @Test func spacesInTheQueryAreOptional() {
        #expect(index(library).search("vs code").first?.item.title == "Visual Studio Code")
        #expect(index(library).search("sys set").first?.item.title == "System Settings")
    }

    @Test func exactNameWinsOverLongerName() {
        let index = index(["Notes Helper Tool", "Notes", "Keynote"])
        #expect(index.search("notes").first?.item.title == "Notes")
    }

    @Test func emptyAndNonsenseQueriesFindNothing() {
        #expect(index(library).search("").isEmpty)
        #expect(index(library).search("   ").isEmpty)
        #expect(index(library).search("zqxj").isEmpty)
    }

    @Test func sentencesDoNotMatchApps() {
        #expect(index(library).search("shut down my computer in 40 minutes").isEmpty)
    }

    @Test func highlightsTheTitle() {
        let hit = index(library).search("term").first
        #expect(hit?.item.title == "Terminal")
        #expect(hit?.titleMatches == [0, 1, 2, 3])
    }

    @Test func boostChangesTheOrder() {
        let index = index(library)
        #expect(index.search("s").first?.item.title != "Stocks")
        let boosted = index.search("s") { $0.title == "Stocks" ? 100 : 0 }
        #expect(boosted.first?.item.title == "Stocks")
    }

    @Test func respectsTheLimit() {
        #expect(index(library).search("s", limit: 3).count == 3)
    }
}

@Suite struct FrecencyTests {
    @Test func aPickedItemGetsABoost() {
        var frecency = Frecency()
        #expect(frecency.boost(for: "app:Ghostty", query: "t") == 0)
        frecency.recordPick("app:Ghostty", query: "t")
        #expect(frecency.boost(for: "app:Ghostty", query: "t") > frecency.boost(for: "app:Ghostty", query: "gh"))
        #expect(frecency.boost(for: "app:Ghostty", query: "gh") > 0)
    }

    @Test func tCanLearnToMeanTheTerminal() {
        let index = index(library)
        var frecency = Frecency()
        #expect(index.search("t").first?.item.title != "Ghostty")
        frecency.recordPick("app:Ghostty", query: "t")
        frecency.recordPick("app:Ghostty", query: "t")
        let boost = frecency.booster(query: "t")
        #expect(index.search("t") { boost($0.id) }.first?.item.title == "Ghostty")
    }

    @Test func boostsFadeWithTime() {
        var frecency = Frecency()
        let then = Date(timeIntervalSince1970: 0)
        frecency.recordPick("app:Safari", query: "saf", now: then)
        let fresh = frecency.boost(for: "app:Safari", query: "saf", now: then)
        let stale = frecency.boost(for: "app:Safari", query: "saf", now: then.addingTimeInterval(120 * 86_400))
        #expect(stale < fresh / 2)
    }

    @Test func boosterAgreesWithBoost() {
        var frecency = Frecency()
        frecency.recordPick("app:Safari", query: "Saf ")
        #expect(frecency.booster(query: "saf")("app:Safari") == frecency.boost(for: "app:Safari", query: "saf"))
    }

    @Test func survivesARoundTripThroughJSON() throws {
        var frecency = Frecency()
        frecency.recordPick("app:Safari", query: "saf", now: Date(timeIntervalSince1970: 1_000))
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        #expect(try decoder.decode(Frecency.self, from: encoder.encode(frecency)) == frecency)
    }
}

@Suite struct AppScannerTests {
    @Test func acronyms() {
        #expect(AppScanner.acronym(of: "Visual Studio Code") == "vsc")
        #expect(AppScanner.acronym(of: "Final Cut Pro") == "fcp")
        #expect(AppScanner.acronym(of: "Safari") == nil)
    }

    @Test func findsTheAppsOnThisMac() {
        let items = AppScanner.scan()
        #expect(items.contains { $0.bundleID == "com.apple.Safari" })
        #expect(items.contains { $0.bundleID == "com.apple.finder" })
        #expect(Set(items.map(\.id)).count == items.count)
    }

    /// Makes an app bundle with nothing in it but an Info.plist.
    private func makeApp(_ path: String, id: String, in folder: URL) throws {
        let contents = folder.appendingPathComponent(path + ".app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    @Test func findsTheToolsInsideEachXcode() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try makeApp("Xcode-beta", id: "com.apple.dt.Xcode", in: folder)
        try makeApp("Xcode-beta.app/Contents/Applications/Icon Composer", id: "com.apple.IconComposer", in: folder)
        try makeApp("Xcode-beta.app/Contents/Applications/New Tool", id: "com.apple.NewTool", in: folder)
        try makeApp("Other", id: "com.example.other", in: folder)
        try makeApp("Other.app/Contents/Applications/Helper", id: "com.example.helper", in: folder)

        func tools() -> [String: String] {
            Dictionary(uniqueKeysWithValues: AppScanner.scan(folders: [folder]).map { ($0.id, $0.title) })
        }
        // A beta on its own needs no label.
        #expect(tools()["app:com.apple.IconComposer"] == "Icon Composer")
        #expect(tools()["app:com.apple.dt.Xcode"] == "Xcode-beta")

        try makeApp("Xcode", id: "com.apple.dt.Xcode", in: folder)
        try makeApp("Xcode.app/Contents/Applications/Icon Composer", id: "com.apple.IconComposer", in: folder)
        let both = tools()
        #expect(both["app:com.apple.dt.Xcode"] == "Xcode")
        #expect(both["app:com.apple.dt.Xcode@Xcode-beta"] == "Xcode-beta")
        #expect(both["app:com.apple.IconComposer"] == "Icon Composer")
        #expect(both["app:com.apple.IconComposer@Xcode-beta"] == "Icon Composer (Xcode-beta)")
        #expect(both["app:com.apple.NewTool"] == "New Tool")
        // Only Xcode is opened up. Other apps' helpers stay out.
        #expect(both["app:com.example.helper"] == nil)
    }

    @Test func findsSettingsPanes() {
        let panes = SettingsPanes.scan()
        #expect(panes.contains { $0.title == "Bluetooth" })
        #expect(panes.contains { $0.title == "Displays" })
    }
}

@Suite struct TypoTests {
    @Test func oneSlipStillFindsTheApp() {
        let apps = index(library + ["Google Chrome"])
        for (typed, title) in [("chrmoe", "Google Chrome"), ("xocde", "Xcode"), ("notse", "Notes"), ("safarii", "Safari"), ("sfaari", "Safari"),
                               ("termnal", "Terminal"), ("calculater", "Calculator"), ("mesages", "Messages")] {
            #expect(apps.search(typed).first?.item.title == title, "\(typed)")
        }
    }

    @Test func nonsenseStillFindsNothing() {
        let apps = index(library)
        for typed in ["zzzz", "qwerty", "saxxxx", "xyz", "nots!", "terminator 2"] { #expect(apps.search(typed).isEmpty, "\(typed)") }
    }

    @Test func typosNeverOutrankARealMatch() {
        #expect(index(library).search("note").first?.item.title == "Notes")
        #expect(index(["Notes", "Noets"]).search("noets").first?.item.title == "Noets")
    }

    @Test func countsSlips() {
        var rows: [Int] = []
        func slips(_ a: String, _ b: String) -> Int { SearchIndex.slips(Array(a.utf16), Array(b.utf16), from: 0, count: b.utf16.count, atMost: 3, rows: &rows) }
        #expect(slips("chrome", "chrome") == 0)
        #expect(slips("chrmoe", "chrome") == 1)
        #expect(slips("chrom", "chrome") == 1)
        #expect(slips("chroome", "chrome") == 1)
        #expect(slips("crhmoe", "chrome") == 2)
        #expect(slips("abcdef", "uvwxyz") == 4)
    }
}

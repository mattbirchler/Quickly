import Foundation
import Testing
@testable import QuicklyKit

/// The table that ships in the app.
private let bundled: EmojiIndex = {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Quickly/Resources/emoji.tsv")
    return EmojiIndex(table: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
}()

private func found(_ query: String, limit: Int = 8, boost: (String) -> Int = { _ in 0 }) -> [String] {
    bundled.search(query, limit: limit, boost: boost).map { bundled.all[$0].character }
}

@Suite struct EmojiIndexTests {
    @Test func loadsTheBundledTable() {
        #expect(bundled.all.count > 1_800)
        #expect(bundled.all.first?.character == "😀")
    }

    @Test func partyFindsThePopperFirstThenThePartyingFace() {
        let results = found("party")
        #expect(results.first == "🎉")
        #expect(results.prefix(3).contains("🥳"))
    }

    @Test func findsByNameKeywordAndPartOfAWord() {
        #expect(found("taco").first == "🌮")
        #expect(found("tada").first == "🎉")
        #expect(found("+1").first == "👍")
        #expect(found("strawb").first == "🍓")
        #expect(found("us").first == "🇺🇸")
        #expect(found("berry").contains("🍓"))
        #expect(found("united states").first == "🇺🇸")
        #expect(found("HEART").first == "❤️")
    }

    @Test func everyWordMustMatch() {
        #expect(found("red heart").first == "❤️")
        #expect(found("heart zzzz").isEmpty)
        #expect(found("zzzz").isEmpty)
    }

    @Test func commonOnesComeFirstAmongGoodMatches() {
        #expect(found("heart").first == "❤️")
        #expect(found("thumb").first == "👍")
        #expect(found("laugh").prefix(3).contains("😂"))
        #expect(found("smile").prefix(8).contains("😊"))
    }

    @Test func anExactNameBeatsALongerOne() {
        #expect(found("fire").first == "🔥")
        #expect(found("cat").first == "🐈")
        #expect(found("dog").first == "🐕")
    }

    @Test func emptyQueryShowsUsedOnesFirstThenEverything() {
        let picks = ["🌮": 30, "🎉": 50]
        let results = found("", limit: 4) { picks[$0] ?? 0 }
        #expect(results == ["🎉", "🌮", "😀", "😃"])
        #expect(bundled.search("").count == bundled.all.count)
    }

    @Test func picksBreakTies() {
        #expect(found("party") { $0 == "🥳" ? 40 : 0 }.first == "🥳")
    }

    @Test func skinTones() throws {
        let wave = try #require(bundled.all.first { $0.character == "👋" })
        #expect(wave.with(tone: 0) == "👋")
        #expect(wave.with(tone: 3) == "👋🏽")
        #expect(wave.with(tone: 9) == "👋")
        let taco = try #require(bundled.all.first { $0.character == "🌮" })
        #expect(!taco.hasTones)
        #expect(taco.with(tone: 3) == "🌮")
        // The variation selector goes when a tone comes in.
        let pointing = try #require(bundled.all.first { $0.character == "☝️" })
        #expect(pointing.with(tone: 1) == "☝🏻")
    }

    @Test func leavesOutVersionsThisMacCannotDraw() {
        let table = "😀\tgrinning face\tsmile\t0\t1.0\t\t61\n🫩\tface with bags under eyes\ttired\t0\t16.0\t\t0\n"
        let index = EmojiIndex(table: table) { $0 != "🫩" }
        #expect(index.all.map(\.character) == ["😀"])
    }

    @Test func survivesHostileInput() {
        _ = bundled.search(String(repeating: "a", count: 5_000))
        _ = bundled.search(":::: ++ 🎉🎉 \t\n")
        #expect(EmojiIndex(table: "not\ta\ttable\n\n\t\t\t\t\t\n").all.isEmpty)
    }

    @Test func searchIsFast() {
        let clock = ContinuousClock()
        let queries = ["p", "pa", "par", "part", "party", "smile", "heart", "flag", "s", "red heart"]
        let elapsed = clock.measure {
            for _ in 0..<20 { for query in queries { _ = bundled.search(query, limit: 72) } }
        }
        // 200 searches. Debug builds are slow, so this only catches disasters.
        #expect(elapsed < .seconds(2))
        print("emoji search: \(elapsed / 200) each")
    }
}

private func look(_ query: String, afterColon: Bool = false, boost: (String) -> Int = { _ in 0 }) -> [String] {
    bundled.lookUp(query, afterColon: afterColon, boost: boost).items.map { bundled.all[$0].character }
}

@Suite struct EmojiLookupTests {
    @Test(arguments: [("uk", "🇬🇧"), ("usa", "🇺🇸"), ("birthdya", "🎂"), ("rokcet", "🚀"), ("thumbsup", "👍"), ("thumbsdown", "👎"),
                      ("ship it", "🚀"), ("phew", "😮‍💨"), ("podcast", "🎙️"), ("<3", "❤️"), ("->", "➡️"), ("shrug", "🤷"), ("lgtm", "👍"),
                      ("fcaepalm", "🤦"), ("ai", "🤖"), ("Thank You", "🙏")])
    func findsWhatPeopleMean(query: String, first: String) {
        #expect(look(query).first == first)
    }

    @Test func otherEndingsStillMatch() {
        #expect(look("celebrating").contains("🎉"))
    }

    @Test func everyAliasAndFaceIsARealEmoji() {
        let known = Set(bundled.all.map(\.character))
        for (word, emoji) in EmojiWords.aliases { for one in emoji { #expect(known.contains(one), "\(word)") } }
        for (word, emoji) in EmojiWords.typed { #expect(known.contains(emoji), "\(word)") }
    }

    @Test func aColonCanBeTheEyesOfAFace() {
        #expect(look(")", afterColon: true) == ["🙂"])
        #expect(look(")").isEmpty)
        // Still on the way to ":dog".
        #expect(look("d", afterColon: true).first == "😄")
        #expect(look("d", afterColon: true).count > 10)
        #expect(look("dog", afterColon: true).first == "🐕")
    }

    @Test func saysWhatItReallySearchedFor() {
        #expect(bundled.lookUp("rokcet").showing == "rocket")
        #expect(bundled.lookUp("thumbsup").showing == "thumbs up")
        #expect(bundled.lookUp("rocket").showing == nil)
        #expect(bundled.lookUp("uk").showing == nil)
    }

    @Test func nonsenseStillFindsNothing() {
        #expect(look("qxqxqx").isEmpty)
        #expect(look("qxv").isEmpty)
        #expect(look("").isEmpty)
        _ = look(String(repeating: "ab", count: 3_000))
    }

    @Test func aFamilyTakesOneCell() {
        #expect(look("shrug") == ["🤷"])
        // Unless one is asked for by name, or it's the one you pick.
        #expect(look("woman shrugging") == ["🤷‍♀️"])
        #expect(look("shrug") { $0 == "🤷‍♂️" ? 8 : 0 } == ["🤷‍♂️"])
        let firefighter = bundled.lookUp("firefighter").items[0]
        #expect(bundled.family(of: firefighter).map { bundled.all[$0].character } == ["🧑‍🚒", "👨‍🚒", "👩‍🚒"])
    }

    @Test func everyFamilyStaysTogetherAndNothingIsLost() {
        let shown = bundled.browse { _ in 0 }.flatMap(\.items)
        #expect(Set(shown).count == shown.count)
        #expect(Set(shown.flatMap(bundled.family)) == Set(bundled.all.indices))
        #expect(bundled.all.count - shown.count == 174)
        #expect(shown.allSatisfy { bundled.family(of: $0).count <= 3 })
    }

    @Test func browsingStartsWithWhatYouPick() {
        let picks = ["🌮": 30, "🤷‍♂️": 50]
        let sections = bundled.browse { picks[$0] ?? 0 }
        #expect(sections.map(\.kind) == EmojiSection.Kind.allCases)
        #expect(sections[0].items.map { bundled.all[$0].character } == ["🤷‍♂️", "🌮"])
        #expect(bundled.browse { _ in 0 }.first?.kind == .smileys)
    }

    @Test func pickingSomethingElseForAWordWins() {
        #expect(look("ship") { $0 == "🛳️" ? 240 : 0 }.first == "🛳️")
    }

    @Test func showsTheWordsThatMatchedFirst() throws {
        let popper = try #require(bundled.all.firstIndex { $0.character == "🎉" })
        let words = bundled.keywords(of: popper, matching: "tad")
        #expect(words.first?.word == "tada" && words.first?.isMatch == true)
        #expect(words.dropFirst().allSatisfy { !$0.isMatch })
        #expect(bundled.keywords(of: popper, matching: "").allSatisfy { !$0.isMatch })
    }

    @Test func spellingDistance() {
        func distance(_ a: String, _ b: String) -> Int? { EmojiWords.distance(Array(a.utf8), Array(b.utf8), limit: 2) }
        #expect(distance("rokcet", "rocket") == 1)
        #expect(distance("hapy", "happy") == 1)
        #expect(distance("birthdya", "birthday") == 1)
        #expect(distance("cat", "elephant") == nil)
    }
}

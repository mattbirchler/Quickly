import Foundation
import Testing
@testable import QuicklyKit

struct SnippetTests {
    @Test func aSnippetIsFoundByNameAndKeyword() throws {
        let snippet = Snippet(name: " Home address ", keyword: "addr", text: "1 Infinite Loop\nCupertino")
        let item = try #require(snippet.searchItem)
        #expect(item.kind == .snippet && item.title == "Home address" && item.aliases == ["addr"])
        #expect(item.id == "snippet:" + snippet.id.uuidString)
        #expect(snippet.summary == "1 Infinite Loop")
        let index = SearchIndex()
        index.replace(with: [item])
        #expect(index.search("addr", limit: 5).first?.item.id == item.id)
        #expect(index.search("home ad", limit: 5).first?.item.id == item.id)
        // The text itself is never searched.
        #expect(index.search("cupertino", limit: 5).isEmpty)
    }

    @Test func unfinishedSnippetsStayOutOfSearch() {
        #expect(Snippet(name: "", text: "x").searchItem == nil)
        #expect(Snippet(name: "Sig", text: "").searchItem == nil)
        #expect(Snippet(name: "Sig", keyword: "two words", text: "x").problem == "A keyword is one word.")
    }

    @Test func placeholdersAreFilledIn() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_798_761_600) // 1 Jan 2027, 00:00 UTC
        let us = Locale(identifier: "en_US")
        func fill(_ text: String, clipboard: String? = "copied") -> String {
            Snippet(name: "n", text: text).filled(now: now, clipboard: clipboard, locale: us, timeZone: utc)
        }
        #expect(fill("Sent {date}.") == "Sent January 1, 2027.")
        #expect(fill("At {time}").hasPrefix("At 12:00"))
        #expect(fill("Re: {clipboard}!") == "Re: copied!")
        #expect(fill("{clipboard}", clipboard: nil) == "")
        // What was copied is never read for placeholders of its own.
        #expect(fill("{clipboard}", clipboard: "{date}") == "{date}")
        #expect(fill("func f() { return {x} } {Date}") == "func f() { return {x} } {Date}")
        #expect(fill("plain") == "plain")
    }
}

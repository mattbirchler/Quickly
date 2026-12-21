import Foundation
import Testing
import QuicklyKit

@Suite struct DictatedQueryTests {
    @Test func previewTracksRevisions() {
        #expect(DictatedQuery.stablePrefix(previous: "", current: "Find") == "")
        #expect(DictatedQuery.stablePrefix(previous: "find my car.", current: "Find my card") == "Find my")
        #expect(DictatedQuery.stablePrefix(previous: "Hello there.", current: "Hello, there everyone") == "Hello, there")
        #expect(DictatedQuery.stablePrefix(previous: "Open my calendar", current: "Open") == "Open")
    }

    @Test func cleansUpSearchTerms() {
        let start = NSRange(location: 0, length: 0)
        #expect(DictatedQuery.insertion(" Safari.\n", in: "", replacing: start) == "Safari")
        #expect(DictatedQuery.insertion("notes.txt.", in: "", replacing: start) == "notes.txt")
        #expect(DictatedQuery.insertion(" ", in: "", replacing: start) == nil)
        #expect(DictatedQuery.insertion("Find\nthis?", in: "", replacing: start) == "Find this?")
    }

    @Test func respectsSelectionAndPrefixes() {
        #expect(DictatedQuery.insertion("red", in: "afox", replacing: NSRange(location: 1, length: 0)) == " red ")
        #expect(DictatedQuery.insertion("wave.", in: ":", replacing: NSRange(location: 1, length: 0)) == "wave")
        let query = "🎵 play this song"
        #expect(DictatedQuery.insertion("another", in: query, replacing: (query as NSString).range(of: "this")) == "another")
        #expect(DictatedQuery.insertion("x", in: "", replacing: NSRange(location: 9, length: 1)) == nil)
    }

    @Test func theLineSlidesOnlyOnceTheSpokenWordsRunOut() {
        #expect(DictatedQuery.scroll(spoken: 200, visible: 400) == 0)
        #expect(DictatedQuery.scroll(spoken: 388, visible: 400) == 0)
        #expect(DictatedQuery.scroll(spoken: 600, visible: 400) == 212)
    }
}

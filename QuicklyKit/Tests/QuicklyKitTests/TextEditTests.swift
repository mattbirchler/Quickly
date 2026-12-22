import Foundation
import Testing
@testable import QuicklyKit

@Suite struct TextEditTests {
    @Test(arguments: ["fix the grammar", "make this shorter", "Translate to Spanish", "please rewrite it", "more formal", "in pirate speak", "shorter",
                      "turn into bullet points", "make a markdown table", "uppercase", "replace every comma with a semicolon", "summarize", "as a haiku",
                      "can you make it friendlier?", "remove duplicates"])
    func knowsAnEdit(request: String) { #expect(TextEdit.isClear(request)) }

    @Test(arguments: ["roll two dice", "make a tea timer", "turn off wifi", "safari", "volume 30", "remind me to call mom", "add 5 minutes", "convert 5 km to mi",
                      "what day is july 4", "in", "", "delete old screenshots",
                      "make a calendar event from this", "add this to my notes", "turn this into a reminder", "make a qr code for this text"])
    func leavesOtherRequestsAlone(request: String) { #expect(!TextEdit.isClear(request)) }

    @Test func exactEditsChangeNothingElse() {
        #expect(TextEdit.exact("uppercase", on: "i cant, no $5\n") == "I CANT, NO $5\n")
        #expect(TextEdit.exact("Make this lowercase.", on: "ABC é") == "abc é")
        #expect(TextEdit.exact("title case", on: "it's what NASA said (again)") == "It's What NASA Said (Again)")
        #expect(TextEdit.exact("make it professional", on: "hey") == nil)
        #expect(TextEdit.exact("uppercase and translate to french", on: "hey") == nil)
    }

    @Test func exactListEdits() {
        #expect(TextEdit.exact("sort alphabetically and remove duplicates", on: "- pears\n- Apples\n- apples\n") == "- Apples\n- pears\n")
        #expect(TextEdit.exact("sort", on: "file10\nfile9") == "file9\nfile10")
        #expect(TextEdit.exact("reverse the lines", on: "a\nb\nc") == "c\nb\na")
        // These need judgment, so they go to the model.
        #expect(TextEdit.exact("sort", on: "pears, apples") == nil)
        #expect(TextEdit.exact("sort", on: "1. pears\n2. apples") == nil)
        #expect(TextEdit.exact("sort", on: "b\n\na") == nil)
    }

    @Test func cleansWhatTheModelWraps() {
        #expect(TextEdit.clean("Hello.", original: "  helo\n\n") == "  Hello.\n\n")
        #expect(TextEdit.clean("```swift\nlet a = 1\n```", original: "let b = 1") == "let a = 1")
        #expect(TextEdit.clean("```\na\n```", original: "```\nb\n```") == "```\na\n```")
        #expect(TextEdit.clean("“Hello there”", original: "helo there") == "Hello there")
        #expect(TextEdit.clean("\"One\" and \"two\"", original: "one and two") == "\"One\" and \"two\"")
        #expect(TextEdit.clean("Text:\nHi", original: "hi") == "Hi")
        #expect(TextEdit.clean("", original: "hi") == "")
    }

    @Test func pointsAtTheWordsThatChanged() {
        let new = "I know the meeting moved"
        let changes = TextEdit.changes(from: "I no the meeting moved too", to: new)
        #expect(changes.added.map { (new as NSString).substring(with: $0) } == ["know"])
        #expect(changes.removed == 2)
        #expect(!changes.isRewrite)
        #expect(TextEdit.changes(from: "same words", to: "same words").added.isEmpty)
        #expect(TextEdit.changes(from: "one two three", to: "uno dos tres").isRewrite)
    }

    @Test func refusesTooMuchTextBeforeStarting() async {
        await #expect(throws: TextEditFailure.tooLong) {
            for try await _ in AppleTextEditor().edit(String(repeating: "a", count: TextEdit.limit + 1), request: "shorter") {}
        }
    }
}

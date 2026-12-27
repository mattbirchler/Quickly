import CoreGraphics
import Testing
@testable import QuicklyKit

@Suite struct EmojiFlightTests {
    @Test func landsJustAfterTheCaretAtTheSizeOfTheLine() {
        let flight = EmojiFlight(from: CGPoint(x: 800, y: 600), to: CGRect(x: 200, y: 300, width: 0, height: 20))
        #expect(flight.end == CGPoint(x: 210, y: 310))
        #expect(flight.size == 20)
        #expect(flight.bend.y > 600)
    }

    @Test func staysQuickAcrossABigScreen() {
        let caret = CGRect(x: 0, y: 0, width: 1, height: 18)
        let near = EmojiFlight(from: CGPoint(x: 60, y: 40), to: caret)
        let far = EmojiFlight(from: CGPoint(x: 5000, y: 2800), to: caret)
        #expect(near.duration < far.duration)
        #expect(far.duration <= 0.4)
    }

    @Test func turnsDownAnswersThatAreNotACaret() {
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        let field = CGRect(x: 120, y: 120, width: 700, height: 4000)
        func isCaret(_ rect: CGRect) -> Bool { EmojiFlight.isCaret(rect, in: field, window: window) }
        #expect(isCaret(CGRect(x: 300, y: 300, width: 0, height: 17)))
        #expect(isCaret(CGRect(x: 119, y: 300, width: 1, height: 17)))
        #expect(!isCaret(.zero))
        #expect(!isCaret(CGRect(x: 0, y: 0, width: 0, height: 17)), "a corner of the screen")
        #expect(!isCaret(CGRect(x: 120, y: 200, width: 700, height: 20)), "the whole line")
        #expect(!isCaret(CGRect(x: 300, y: 3000, width: 0, height: 17)), "scrolled out of sight")
        #expect(!isCaret(CGRect(x: 300, y: 300, width: CGFloat.infinity, height: 17)))
    }
}

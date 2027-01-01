import CoreGraphics
import Testing
@testable import QuicklyKit

struct WindowMoveTests {
    private let main = CGRect(x: 0, y: 30, width: 1441, height: 870)
    private let side = CGRect(x: 1441, y: 0, width: 2000, height: 1000)
    private let window = CGRect(x: 100, y: 100, width: 600, height: 400)

    @Test func halvesCoverTheScreenWithNoGap() throws {
        let left = try #require(WindowMove.leftHalf.frame(for: window, screens: [main]))
        let right = try #require(WindowMove.rightHalf.frame(for: window, screens: [main]))
        #expect(left.maxX == right.minX)
        #expect(left.union(right) == main)
        let top = try #require(WindowMove.topHalf.frame(for: window, screens: [main]))
        let bottom = try #require(WindowMove.bottomHalf.frame(for: window, screens: [main]))
        #expect(top.maxY == bottom.minY)
        #expect(top.union(bottom) == main)
        #expect(WindowMove.maximize.frame(for: window, screens: [main]) == main)
    }

    @Test func centerKeepsTheSizeUnlessItIsTooBig() {
        #expect(WindowMove.center.frame(for: window, screens: [main])?.size == window.size)
        #expect(WindowMove.center.frame(for: CGRect(x: 0, y: 0, width: 5000, height: 5000), screens: [main]) == main)
    }

    @Test func nextDisplayKeepsItsShareAndComesBack() throws {
        #expect(WindowMove.nextDisplay.frame(for: window, screens: [main]) == nil)
        #expect(WindowMove.nextDisplay.frame(for: main, screens: [main, side]) == side)
        #expect(WindowMove.nextDisplay.frame(for: side, screens: [main, side]) == main)
        // Hanging off an edge, it still lands fully on the other display.
        let moved = try #require(WindowMove.nextDisplay.frame(for: CGRect(x: -200, y: 700, width: 800, height: 600), screens: [main, side]))
        #expect(side.contains(moved))
    }

    @Test func usesTheDisplayHoldingMostOfTheWindow() {
        #expect(WindowMove.screen(of: CGRect(x: 1400, y: 100, width: 400, height: 300), in: [main, side]) == 1)
        #expect(WindowMove.screen(of: CGRect(x: -900, y: 100, width: 400, height: 300), in: [main, side]) == 0)
        #expect(WindowMove.screen(of: window, in: []) == nil)
    }

    @Test func requestsAreUnderstood() {
        for (query, move) in [("left half", WindowMove.leftHalf), ("move the window to the right", .rightHalf), ("maximize", .maximize),
                              ("center this window", .center), ("next display", .nextDisplay)] {
            #expect(MacCommand.matches(query) == [.init(command: .window(move), isExact: true)], "\(query)")
        }
        #expect(MacCommand.matches("left").first == .init(command: .window(.leftHalf), isExact: false))
    }

    @Test func thirdsAndQuartersTile() throws {
        let thirds = try [WindowMove.leftThird, .centerThird, .rightThird].map { try #require($0.frame(for: window, screens: [main])) }
        #expect(thirds[0].minX == main.minX && thirds[0].maxX == thirds[1].minX && thirds[1].maxX == thirds[2].minX && thirds[2].maxX == main.maxX)
        let wide = try #require(WindowMove.leftTwoThirds.frame(for: window, screens: [main]))
        #expect(wide.maxX == thirds[2].minX)
        #expect(WindowMove.rightTwoThirds.frame(for: window, screens: [main])?.minX == thirds[0].maxX)
        let corners = try [WindowMove.topLeft, .topRight, .bottomLeft, .bottomRight].map { try #require($0.frame(for: window, screens: [main])) }
        #expect(corners[0].maxX == corners[1].minX && corners[0].maxY == corners[2].minY && corners[3].maxX == main.maxX && corners[3].maxY == main.maxY)
        #expect(corners.reduce(0) { $0 + $1.width * $1.height } == main.width * main.height)
    }

    @Test func previousDisplayGoesTheOtherWay() {
        let third = CGRect(x: 3441, y: 0, width: 1000, height: 1000)
        #expect(WindowMove.previousDisplay.frame(for: main, screens: [main, side, third]) == third)
        #expect(WindowMove.previousDisplay.frame(for: main, screens: [main]) == nil)
    }

    @Test func newPlacesAreAskedForByName() {
        for (query, move) in [("left third", WindowMove.leftThird), ("top left", .topLeft), ("right two thirds", .rightTwoThirds),
                              ("previous display", .previousDisplay), ("full screen", .fullScreen), ("minimize", .minimize),
                              ("move window to bottom right", .bottomRight), ("maximize", .maximize), ("left half", .leftHalf)] {
            #expect(MacCommand.matches(query) == [.init(command: .window(move), isExact: true)], "\(query)")
        }
    }
}

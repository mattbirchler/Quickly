import Foundation
import Testing
@testable import QuicklyKit

struct OpenWindowsTests {
    let windows = [
        OpenWindow(id: 0, app: "Safari", title: "Birchtree"),
        OpenWindow(id: 1, app: "Safari", title: "Invoice 42 – Stripe"),
        OpenWindow(id: 2, app: "Xcode", title: "Quickly — LauncherController.swift"),
        OpenWindow(id: 3, app: "Numbers", title: "Invoices 2026", isMinimized: true),
    ]

    @Test func theListIsAskedForByName() {
        #expect(OpenWindow.query("windows") == "")
        #expect(OpenWindow.query("Windows  invoice") == "invoice")
        #expect(OpenWindow.query("switch window Safari Birch") == "Safari Birch")
        #expect(OpenWindow.query("switch to window x") == "x")
        #expect(OpenWindow.query("switch windows") == "")
        // Still an app search, and still a window move.
        #expect(OpenWindow.query("window") == nil)
        #expect(OpenWindow.query("windows11.iso") == nil)
        #expect(OpenWindow.query("switch") == nil)
        #expect(OpenWindow.query("left half") == nil)
    }

    @Test func wordsNarrowByTitleAndApp() {
        #expect(OpenWindow.search("", in: windows, limit: 3).map(\.id) == [0, 1, 2])
        #expect(OpenWindow.search("invoice", in: windows, limit: 9).map(\.id) == [1, 3])
        #expect(OpenWindow.search("safari invoice", in: windows, limit: 9).map(\.id) == [1])
        #expect(OpenWindow.search("XCODE launcher", in: windows, limit: 9).map(\.id) == [2])
        #expect(OpenWindow.search("nothing", in: windows, limit: 9).isEmpty)
        #expect(OpenWindow.search("safari", in: windows, limit: 1).map(\.id) == [0])
    }

    @Test func linksOnlyShowThings() throws {
        func link(_ text: String) -> QuicklyLink? { URL(string: text).flatMap(QuicklyLink.init) }
        #expect(link("quickly://") == .launcher(""))
        #expect(link("quickly://open") == .launcher(""))
        #expect(link("quickly://search?q=5%20km%20in%20mi") == .launcher("5 km in mi"))
        #expect(link("QUICKLY://Search?Query=saf") == .launcher("saf"))
        #expect(link("quickly:search?q=saf") == .launcher("saf"))
        #expect(link("quickly://windows?q=invoice") == .windows("invoice"))
        #expect(link("quickly://emoji") == .emoji)
        #expect(link("quickly://clipboard") == .clipboard)
        #expect(link("quickly://settings") == .settings)
        #expect(link("quickly://skills") == .skills)
        #expect(link("quickly://usage") == .usage)
        #expect(link("quickly://run?q=rm") == nil)
        #expect(link("https://search?q=x") == nil)
        #expect(link("quickly://search?q=a%0Ab") == .launcher("ab"))
        let long = try #require(QuicklyLink.search(String(repeating: "a", count: 900)))
        #expect(QuicklyLink(long) == .launcher(String(repeating: "a", count: 300)))
        #expect(QuicklyLink.search("a&b=c d")?.absoluteString == "quickly://search?q=a%26b%3Dc%20d")
        #expect(QuicklyLink.search("a&b=c d").flatMap(QuicklyLink.init) == .launcher("a&b=c d"))
    }
}

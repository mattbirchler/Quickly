import Testing
@testable import QuicklyKit

@Suite struct MenuCommandTests {
    private let menu = [
        MenuCommand(title: "New Window", path: ["File"], shortcut: "⌘N"),
        MenuCommand(title: "Export as PDF…", path: ["File"]),
        MenuCommand(title: "PDF…", path: ["File", "Export To"]),
        MenuCommand(title: "Print…", path: ["File"], shortcut: "⌘P"),
        MenuCommand(title: "Print Setup Options…", path: ["File"]),
        MenuCommand(title: "Zoom In", path: ["View"]),
        MenuCommand(title: "Zoom Out", path: ["View"]),
        MenuCommand(title: "Résumé", path: ["Window"]),
    ]
    private func titles(_ query: String) -> [String] { MenuCommand.search(query, in: menu, limit: 5).map(\.title) }

    @Test func findsByWordsInAnyOrderAndByMenu() {
        #expect(titles("export pdf") == ["Export as PDF…", "PDF…"])
        #expect(titles("pdf exp").first == "Export as PDF…")
        #expect(titles("view zoom") == ["Zoom In", "Zoom Out"])
        #expect(titles("resume") == ["Résumé"])
        // A submenu's name finds what's in it, after commands with the word in their own name.
        #expect(titles("export") == ["Export as PDF…", "PDF…"])
    }

    @Test func ordersTheClosestNameFirst() {
        #expect(titles("print") == ["Print…", "Print Setup Options…"])
        #expect(titles("zoom o") == ["Zoom Out"])
    }

    @Test func leavesOutLooseMatches() {
        #expect(titles("file").isEmpty)
        #expect(titles("rint").isEmpty)
        #expect(titles("export cats").isEmpty)
        #expect(titles("…").isEmpty)
    }

    @Test func knowsAFullName() {
        #expect(menu[5].isNamed("zoom in"))
        #expect(menu[1].isNamed("Export as PDF"))
        #expect(!menu[7].isNamed("resume"))
        #expect(!menu[5].isNamed("zoom"))
    }

    @Test func writesShortcuts() {
        #expect(MenuCommand.shortcut(character: "s", glyph: nil, modifiers: 1) == "⇧⌘S")
        #expect(MenuCommand.shortcut(character: nil, glyph: 100, modifiers: 6) == "⌃⌥⌘←")
        #expect(MenuCommand.shortcut(character: nil, glyph: 111, modifiers: 8) == "F1")
        #expect(MenuCommand.shortcut(character: "", glyph: nil, modifiers: 0) == nil)
        #expect(MenuCommand.shortcut(character: "\u{F704}", glyph: nil, modifiers: 0) == nil)
    }
}

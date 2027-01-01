import Foundation
import Testing
import QuicklyKit

@Suite struct LauncherCommandTests {
    @Test func matchesOnlyCommandsForQuickly() {
        #expect(LauncherCommand(query: " quit ") == .quit)
        #expect(LauncherCommand(query: "QUIT  Quickly") == .quit)
        #expect(LauncherCommand(query: "Restart") == .restart)
        #expect(LauncherCommand(query: "Check for  updates") == .checkForUpdates)
        #expect(LauncherCommand(query: "update my mac") == nil)
        #expect(LauncherCommand(query: "restart quickly") == .restart)
        #expect(LauncherCommand(query: "relaunch Quickly") == .restart)
        for text in ["qui", "quit Safari", "restart my Mac", "restart in 10 minutes", "restart?", ""] {
            #expect(LauncherCommand(query: text) == nil)
        }
    }

    @Test func filtersActionsByWholeSetOfWords() {
        #expect(ActionFilter.matches("Set Keyboard Shortcut", query: "short KEY"))
        #expect(ActionFilter.matches("Open in Editor", query: ""))
        #expect(!ActionFilter.matches("Show in Finder", query: "open finder"))
    }

    @Test func defaultTypographyRespectsAnExplicitFont() throws {
        var legacy = ThemeLibrary()
        legacy.apply(.monochrome)
        let old = String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self)
            .replacingOccurrences(of: "instrument", with: "system")
        var library = try JSONDecoder().decode(ThemeLibrary.self, from: Data(old.utf8))
        #expect(library.active.font == .system)
        library.updateBuiltInTypeface()
        #expect(library.active.font == .instrument)
        var customized = library.active
        customized.font = .system
        customized.name = "Use macOS type"
        library.apply(customized)
        library.updateBuiltInTypeface()
        #expect(library.active == customized)
        #expect(PanelKit.instructions.contains("Instrument Sans"))
        #expect(PanelKit.typography.contains("font-family:inherit"))
        #expect(!PanelKit.typography.contains("!important"))
        #expect(PanelKit.mimeType(for: "InstrumentSans.ttf") == "font/ttf")
    }
}

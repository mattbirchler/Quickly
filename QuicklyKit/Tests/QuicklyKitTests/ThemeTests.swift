import Foundation
import Testing
@testable import QuicklyKit

@Suite struct ThemeTests {
    @Test func launcherRoutesThemeCommands() {
        #expect(ThemeRequest.prompt(for: " Themes ") == "")
        #expect(ThemeRequest.prompt(for: "theme Warm paper") == "Warm paper")
        #expect(ThemeRequest.prompt(for: "/theme deep blue") == "deep blue")
        #expect(ThemeRequest.prompt(for: "Theme: Orbit") == "Orbit")
        #expect(ThemeRequest.prompt(for: "Make Quickly look like a paperback") != nil)
        #expect(ThemeRequest.prompt(for: "change the theme of my editor") == nil)
        #expect(ThemeRequest.prompt(for: "make a timer with a purple theme") == nil)
        #expect(ThemeRequest.prompt(for: "themepark") == nil)
        #expect(ThemeRequest.prompt(for: "Change Quickly’s colors to violet") != nil)
        #expect(ThemeRequest.prompt(for: "make quickly more responsive") == nil)
        #expect(ThemeRequest.prompt(for: "make Quickly look up train times") == nil)
        #expect(ThemeRequest.prompt(for: "Make the launcher look like a terminal") != nil)
    }

    @Test func presetsAreLocalAndMonochromeKeepsItsOriginalColors() {
        let library = ThemeLibrary()
        #expect(library.named("pine")?.name == "Pine")
        #expect(library.active == .silver)
        #expect(library.named("silver") == .silver)
        #expect(library.named("ICE") == .ice)
        #expect(library.named("Monochrome") == .monochrome)
        #expect(QuicklyTheme.monochrome.light.resolved(dark: false).selection.hex == "#DDDDDD")
        #expect(QuicklyTheme.monochrome.dark.resolved(dark: true).muted.hex == "#BFBFBF")
    }

    @Test func theGlowingThemesAreReadable() {
        #expect(ThemeLibrary().named("ember") == .ember)
        #expect(Set(QuicklyTheme.presets.map(\.name)).count == QuicklyTheme.presets.count)
        for theme in QuicklyTheme.glowing {
            for dark in [false, true] {
                let palette = (dark ? theme.dark : theme.light).resolved(dark: dark)
                #expect(palette.text.contrast(with: palette.background) >= 7, "\(theme.name)")
                #expect(palette.text.contrast(with: palette.selection) >= 7, "\(theme.name)")
                #expect(palette.accent.contrast(with: palette.background) >= 4.5, "\(theme.name)")
                #expect(palette.muted.contrast(with: palette.background) >= 4.5, "\(theme.name)")
                // The launcher darkens toward its bottom edge in the dark. Text only gains contrast there.
                let floor = palette.background.mixed(toward: ThemeColor(0), by: 0.34)
                if dark { #expect(palette.text.contrast(with: floor) >= palette.text.contrast(with: palette.background)) }
            }
        }
    }

    @Test func selectionAndReturnStayReadableInBothAppearances() {
        for theme in [QuicklyTheme.silver, .ice] {
            for dark in [false, true] {
                let palette = (dark ? theme.dark : theme.light).resolved(dark: dark)
                // The strongest end of the row gradient and the key at its opposite end.
                let row = palette.selection.mixed(toward: palette.accent, by: 0.09)
                let key = theme == .ice ? palette.accent : palette.selection.mixed(toward: palette.accent, by: 0.12)
                let arrow = theme == .ice ? palette.background : palette.accent
                #expect(palette.text.contrast(with: row) >= 7)
                #expect(palette.muted.contrast(with: row) >= 4.5)
                #expect(arrow.contrast(with: key) >= 4.5)
            }
        }
    }

    @Test func savedChoicesOverrideTheDefault() throws {
        var library = ThemeLibrary()
        for theme in [QuicklyTheme.ice, .monochrome, .silver] {
            let previous = library.active
            library.apply(theme)
            library = try JSONDecoder().decode(ThemeLibrary.self, from: JSONEncoder().encode(library))
            library.updateBuiltInTypeface()
            #expect(library.active == theme)
            #expect(library.previous == previous)
            #expect(library.saved.isEmpty)
        }
    }

    @Test func designUsesADataOnlyRequest() throws {
        let request = try ThemeRequest.request("Warm paper", base: .monochrome)
        #expect(request.prompt.contains("Warm paper"))
        #expect(request.prompt.contains("Monochrome"))
        #expect(request.arguments.contains("--strict-mcp-config"))
        let index = try #require(request.arguments.firstIndex(of: "--tools"))
        #expect(request.arguments[index+1] == "")
        let schema = try #require(request.schema)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any])
        #expect(object["additionalProperties"] as? Bool == false)
        #expect((object["required"] as? [String])?.count == 5)
    }

    @Test func invalidResponsesFailBeforeApplying() throws {
        let json = String(decoding: try JSONEncoder().encode(QuicklyTheme.monochrome), as: UTF8.self)
        func decode(_ text: String) throws -> QuicklyTheme {
            try ThemeRequest.decode(ClaudeReply(text: "", structured: Data(text.utf8), costUSD: 0, sessionID: nil, durationMS: 0))
        }
        #expect(try decode(json) == .monochrome)
        for (key, invalid) in [("#FCFCFC", "#123"), ("#FCFCFC", "#zzzzzz"), ("instrument", "path"),
                               ("soft", "1000"), ("Monochrome", "   ")] {
            #expect(throws: ClaudeFailure.self) { try decode(json.replacingOccurrences(of: key, with: invalid)) }
        }
        #expect(throws: ClaudeFailure.self) { try decode("{}") }
    }

    @Test func readableEvenWithExtremeUserChoices() {
        let colors: [UInt32] = [0, 0xffffff, 0x808080, 0x00ff00, 0x0000ff, 0xff0000, 0xa937f1]
        for dark in [false, true] {
            for bg in colors {
                for fg in colors {
                    let theme = ThemePalette(background: bg, text: fg, accent: fg).resolved(dark: dark)
                    for surface in [theme.background, theme.selection, theme.selection.mixed(toward: theme.text, by: 0.085)] {
                        for color in [theme.text, theme.muted, theme.accent] {
                            #expect(color.contrast(with: surface) >= 4.5)
                        }
                    }
                    #expect(theme.accent.contrast(with: theme.background.mixed(toward: theme.accent, by: 0.17)) >= 4.5)
                }
            }
        }
    }

    @Test func applyingAndRestoringPreserveOriginals() throws {
        var library = ThemeLibrary()
        var draft = library.active
        draft.font = .mono
        library.apply(draft)
        #expect(library.active.name == "Silver 2")
        #expect(library.previous == .silver)
        let custom = library.active
        library.remove(custom)
        #expect(library.active == custom)
        let saved = try JSONEncoder().encode(library)
        library = try JSONDecoder().decode(ThemeLibrary.self, from: saved)
        #expect(library.active == custom)
        library.apply(try #require(library.previous))
        #expect(library.active == .silver)
        #expect(library.saved == [custom])
        library.remove(custom)
        #expect(library.previous == nil)
        #expect(library.saved.isEmpty)
    }
}

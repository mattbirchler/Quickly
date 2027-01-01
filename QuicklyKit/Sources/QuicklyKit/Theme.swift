import Foundation

/// An opaque sRGB color. The only accepted document representation is #RRGGBB.
public struct ThemeColor: Codable, Equatable, Sendable {
    public let red, green, blue: Double

    public init(_ rgb: UInt32) {
        red = Double((rgb >> 16) & 255) / 255
        green = Double((rgb >> 8) & 255) / 255
        blue = Double(rgb & 255) / 255
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let hex = try container.decode(String.self)
        guard hex.first == "#", hex.utf8.count == 7, hex.dropFirst().allSatisfy(\.isHexDigit),
              let value = UInt32(hex.dropFirst(), radix: 16) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected #RRGGBB")
        }
        self.init(value)
    }

    public var hex: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }

    private var luminance: Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public func contrast(with other: Self) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func mixed(toward other: Self, by amount: Double) -> Self {
        func blend(_ a: Double, _ b: Double) -> UInt32 {
            UInt32(((a + (b - a) * amount) * 255).rounded())
        }
        return Self(blend(red, other.red) << 16 | blend(green, other.green) << 8 | blend(blue, other.blue))
    }

    /// Keep the requested hue, mixing in only enough black or white to pass.
    func adjusted(toward end: Self, until passes: (Self) -> Bool) -> Self {
        if passes(self) { return self }
        var lower = 0.0, upper = 1.0
        for _ in 0..<10 {
            let middle = (lower + upper) / 2
            if passes(mixed(toward: end, by: middle)) { upper = middle } else { lower = middle }
        }
        return mixed(toward: end, by: upper)
    }
}

public struct ThemePalette: Codable, Equatable, Sendable {
    public var background, text, accent: ThemeColor

    public init(background: UInt32, text: UInt32, accent: UInt32) {
        self.background = ThemeColor(background)
        self.text = ThemeColor(text)
        self.accent = ThemeColor(accent)
    }

    public struct Resolved: Equatable, Sendable {
        public let background, text, accent, muted, selection: ThemeColor
    }

    /// Check the worst case, including the highlight under a pressed row.
    /// Compute once per edit, never on the launcher's keystroke path.
    public func resolved(dark: Bool) -> Resolved {
        // Keep the original monochrome selection and secondary text exactly
        // as shipped, even when changing only the font or corner radius.
        if self == (dark ? QuicklyTheme.monochrome.dark : QuicklyTheme.monochrome.light) {
            return Resolved(background: background, text: text, accent: accent,
                            muted: ThemeColor(dark ? 0xBFBFBF : 0x525252),
                            selection: ThemeColor(dark ? 0x3C3C3C : 0xDDDDDD))
        }
        let black = ThemeColor(0), white = ThemeColor(0xFFFFFF)
        let paper = dark ? black : white, ink = dark ? white : black
        let bg = background.adjusted(toward: paper) { $0.contrast(with: ink) >= 14 }
        let accent = accent.adjusted(toward: ink) { color in
            color.contrast(with: bg) >= 5.5 &&
            color.contrast(with: bg.mixed(toward: color, by: 0.17)) >= 4.5
        }
        let selection = bg.mixed(toward: accent, by: dark ? 0.15 : 0.135)
        let surfaces = [bg, bg.mixed(toward: ink, by: 0.1), selection.mixed(toward: ink, by: 0.085)]
        func readable(_ color: ThemeColor, minimum: Double) -> ThemeColor {
            color.adjusted(toward: ink) { c in surfaces.allSatisfy { c.contrast(with: $0) >= minimum } }
        }
        let text = readable(text, minimum: 7)
        let muted = readable(text.mixed(toward: bg, by: dark ? 0.22 : 0.23), minimum: 4.6)
        return Resolved(background: bg, text: text, accent: readable(accent, minimum: 4.6),
                        muted: muted, selection: selection)
    }
}

/// A theme is data only. No executable code, HTML, file paths or remote assets.
public struct QuicklyTheme: Codable, Equatable, Sendable {
    public enum Typeface: String, Codable, Sendable, CaseIterable { case instrument, system, rounded, serif, mono }
    public enum Corners: String, Codable, Sendable, CaseIterable { case crisp, soft, round }
    public var name: String
    public var light, dark: ThemePalette
    public var font: Typeface
    public var corners: Corners

    public static let silver = Self(name: "Silver",
        light: .init(background: 0xF7F8FA, text: 0x202226, accent: 0x2E3946),
        dark: .init(background: 0x1C1E21, text: 0xF4F5F6, accent: 0xE4EAF1), font: .instrument, corners: .soft)
    public static let ice = Self(name: "Ice",
        light: .init(background: 0xF6FAFF, text: 0x162334, accent: 0x005C86),
        dark: .init(background: 0x121A24, text: 0xEFF5FC, accent: 0x8BDCFF), font: .instrument, corners: .soft)
    public static let monochrome = Self(name: "Monochrome",
        light: .init(background: 0xFCFCFC, text: 0x202020, accent: 0x141414),
        dark: .init(background: 0x191919, text: 0xEDEDED, accent: 0xFAFAFA), font: .instrument, corners: .soft)
    /// Dict's five schemes: a near-black panel lit in one color.
    public static let ember = Self(name: "Ember",
        light: .init(background: 0xFEF9F5, text: 0x2E170D, accent: 0xCC4D0F),
        dark: .init(background: 0x1A1417, text: 0xFFF2E6, accent: 0xFFB066), font: .instrument, corners: .soft)
    public static let glowing = [
        ember,
        Self(name: "Phosphor", light: .init(background: 0xF6FCF7, text: 0x0D2617, accent: 0x12803D),
             dark: .init(background: 0x121A14, text: 0xEBFFF0, accent: 0x8CF2A6), font: .instrument, corners: .soft),
        Self(name: "Glacier", light: .init(background: 0xF6FAFF, text: 0x0D1A33, accent: 0x0D66CC),
             dark: .init(background: 0x12171F, text: 0xEBF7FF, accent: 0x8CD9FF), font: .instrument, corners: .soft),
        Self(name: "Ultraviolet", light: .init(background: 0xFAF7FF, text: 0x211238, accent: 0x7338D6),
             dark: .init(background: 0x17121F, text: 0xF5EDFF, accent: 0xD9A6FF), font: .instrument, corners: .soft),
        Self(name: "Graphite", light: .init(background: 0xF9F9F9, text: 0x1A1A1A, accent: 0x4D4D4D),
             dark: .init(background: 0x171717, text: 0xF5F5F5, accent: 0xD9D9D9), font: .instrument, corners: .soft),
    ]
    public static let presets = [
        silver, ice, monochrome] + glowing + [
        Self(name: "Pine", light: .init(background: 0xF4FAF6, text: 0x142F25, accent: 0x006446),
             dark: .init(background: 0x101E1B, text: 0xDEF4EA, accent: 0x7CF0C0), font: .rounded, corners: .round),
        Self(name: "Ink", light: .init(background: 0xFFF9ED, text: 0x38261F, accent: 0x8A3620),
             dark: .init(background: 0x241C1B, text: 0xF6E8D6, accent: 0xFFA476), font: .serif, corners: .crisp),
        Self(name: "Orbit", light: .init(background: 0xF4F5FF, text: 0x222142, accent: 0x5630B4),
             dark: .init(background: 0x18172C, text: 0xE6E3FF, accent: 0xBDA7FF), font: .mono, corners: .soft)
    ]

    public var validName: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && name.count <= 40 && name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
}

/// Saved variations are independent snapshots. Editing a preset or refining a
/// generated theme leaves the earlier version available.
public struct ThemeLibrary: Codable, Equatable, Sendable {
    /// Ember for a new install. Anyone who has applied a theme keeps theirs.
    public private(set) var active = QuicklyTheme.ember
    public private(set) var previous: QuicklyTheme?
    public private(set) var saved: [QuicklyTheme] = []
    public init() {}

    /// Upgrade only the exact built-in preset. Named custom themes that
    /// requested the macOS system font must keep it.
    public mutating func updateBuiltInTypeface() {
        var original = QuicklyTheme.monochrome
        original.font = .system
        if active == original { active = .monochrome }
        if previous == original { previous = .monochrome }
    }

    public var choices: [QuicklyTheme] { QuicklyTheme.presets + saved }

    public func named(_ name: String) -> QuicklyTheme? {
        choices.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public mutating func apply(_ draft: QuicklyTheme) {
        guard draft.validName, draft != active else { return }
        var theme = draft
        if !choices.contains(theme) {
            let base = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
            theme.name = base
            var suffix = 2
            while named(theme.name) != nil {
                theme.name = "\(base.prefix(39 - String(suffix).count)) \(suffix)"
                suffix += 1
            }
            saved.insert(theme, at: 0)
        }
        previous = active
        active = theme
    }

    public mutating func remove(_ theme: QuicklyTheme) {
        guard theme != active, saved.contains(theme) else { return }
        saved.removeAll { $0 == theme }
        if previous == theme { previous = nil }
    }
}

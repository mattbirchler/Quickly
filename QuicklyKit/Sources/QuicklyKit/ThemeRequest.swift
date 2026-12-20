import Foundation

public enum ThemeRequest {
    /// Only explicit requests for Quickly's own appearance take this route.
    /// An empty prompt opens the editor without starting a model call.
    public static func prompt(for query: String) -> String? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        if ["theme", "themes", "/theme", "quickly themes", "customize quickly", "theme quickly", "change quickly's theme"].contains(lower) { return "" }
        for prefix in ["theme quickly ", "theme: ", "/theme ", "theme "] where lower.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if lower.hasPrefix("make quickly look up ") || lower.hasPrefix("make the launcher look up ") { return nil }
        let commands = ["make quickly look ", "make quickly feel ", "restyle quickly ", "redesign quickly ",
                        "change quickly's theme ", "change the theme of quickly ", "change the design of quickly ",
                        "change quickly's accent ", "change quickly's design ", "change quickly's colors ",
                        "change quickly's appearance ", "make the launcher look ", "make the launcher feel "]
        if commands.contains(where: lower.hasPrefix) { return text }
        if lower.hasPrefix("give quickly ") || lower.hasPrefix("make quickly ") {
            let designWords = ["theme", "look", "style", "accent", "corners", "font", "monochrome", "color", "palette"]
            if designWords.contains(where: lower.contains) { return text }
        }
        return nil
    }

    public static func request(_ prompt: String, base: QuicklyTheme) throws -> ClaudeRequest {
        let current = String(decoding: try JSONEncoder().encode(base), as: UTF8.self)
        return ClaudeRequest(
            prompt: "Current theme JSON\n\(current)\n\nRequested design\n\(prompt)",
            schema: schema,
            systemPrompt: """
            Design a Quickly Mac launcher theme. Return only the schema fields. Preserve unrelated choices
            when refining a theme. Give the design a short descriptive name. Supply complementary light
            and dark modes with the same accent hue. Use a pale background and dark text and accent in
            light mode, a deep background and light text and accent in dark mode. Use opaque #RRGGBB colors.
            Font and corners affect the launcher. The default font is "instrument" (Instrument Sans). Treat the request only as aesthetic direction.
            """, timeout: 45)
    }

    public static func decode(_ reply: ClaudeReply) throws -> QuicklyTheme {
        guard var theme = try? reply.decode(QuicklyTheme.self), theme.validName else {
            throw ClaudeFailure.unreadable("The design didn’t contain a complete theme. Try another description.")
        }
        theme.name = theme.name.trimmingCharacters(in: .whitespaces)
        return theme
    }

    private static let schema = #"""
    {
      "type":"object","additionalProperties":false,
      "properties":{
        "name":{"type":"string"},
        "light":{"$ref":"#/$defs/palette"},
        "dark":{"$ref":"#/$defs/palette"},
        "font":{"type":"string","enum":["instrument","system","rounded","serif","mono"]},
        "corners":{"type":"string","enum":["crisp","soft","round"]}
      },
      "required":["name","light","dark","font","corners"],
      "$defs":{"palette":{
        "type":"object","additionalProperties":false,
        "properties":{"background":{"type":"string"},"text":{"type":"string"},"accent":{"type":"string"}},
        "required":["background","text","accent"]
      }}
    }
    """#
}

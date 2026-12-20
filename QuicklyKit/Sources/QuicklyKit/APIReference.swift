import Foundation

public enum APIReference {
    /// Keep structured specs searchable in the builder's working directory.
    /// HTML is read as inert text. No scripts or embedded resources are loaded.
    public static func documentation(_ data: Data) throws -> String {
        var text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<") {
            for pattern in [#"(?is)<(script|style|svg)\b[^>]*>.*?</\1>"#, #"<[^>]+>"#] {
                text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            }
            text = text.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
            text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        } else if text.hasPrefix("{"), let json = try? JSONSerialization.jsonObject(with: data),
                  let formatted = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            text = String(decoding: formatted, as: UTF8.self)
        }
        guard text.count > 40 else { throw APIProblem("No readable docs. Use a public Markdown or OpenAPI page.") }
        return text
    }
}

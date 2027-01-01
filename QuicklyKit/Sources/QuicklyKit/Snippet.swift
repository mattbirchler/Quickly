import Foundation

/// A piece of saved text, found in the launcher by its name or keyword and
/// pasted into the app in front.
public struct Snippet: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// A short second name: "addr".
    public var keyword: String
    public var text: String

    public init(id: UUID = UUID(), name: String, keyword: String = "", text: String) {
        self.id = id
        self.name = name
        self.keyword = keyword
        self.text = text
    }

    public static let idPrefix = "snippet:"

    public var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give it a name." }
        if keyword.contains(" ") { return "A keyword is one word." }
        if text.isEmpty { return "Add the text to paste." }
        return nil
    }

    /// The snippet as something the launcher can find. Only its name and
    /// keyword are searched, never its text.
    public var searchItem: SearchItem? {
        guard problem == nil, let url = URL(string: "quickly-snippet:" + id.uuidString) else { return nil }
        return SearchItem(id: Self.idPrefix + id.uuidString, kind: .snippet, title: name.trimmingCharacters(in: .whitespaces),
                          url: url, aliases: keyword.isEmpty ? [] : [keyword])
    }

    /// One line of the text, for a row in a list.
    public var summary: String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return String(line.trimmingCharacters(in: .whitespaces).prefix(80))
    }

    /// The words that stand for something else, and what each becomes.
    public static let placeholders: [(word: String, meaning: String)] = [
        ("{date}", "today’s date"), ("{time}", "the time now"), ("{clipboard}", "what you last copied"),
    ]

    /// The text to paste, with {date}, {time} and {clipboard} filled in.
    /// What's on the clipboard is put in as it is: a placeholder inside it stays a placeholder.
    public func filled(now: Date = Date(), clipboard: String?, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        guard text.contains("{") else { return text }
        var day = Date.FormatStyle(date: .long, time: .omitted, locale: locale)
        day.timeZone = timeZone
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        time.timeZone = timeZone
        let values = ["{date}": now.formatted(day), "{time}": now.formatted(time), "{clipboard}": clipboard ?? ""]
        var result = "", rest = Substring(text)
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            rest = rest[open...]
            if let match = values.first(where: { rest.hasPrefix($0.key) }) {
                result += match.value
                rest = rest.dropFirst(match.key.count)
            } else {
                result.append("{")
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }
}

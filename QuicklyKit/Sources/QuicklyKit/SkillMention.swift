import Foundation

/// A query that starts with "@": it names the skill it's for, so nothing
/// has to guess.
public enum SkillMention: Equatable, Sendable {
    /// Still choosing: "@te". The text is what to filter by.
    case picking(String)
    /// "@Tea timer 5 minutes". `length` is the UTF-16 length of the mention
    /// itself, "@Tea timer", for marking it in the field.
    case named(id: String, rest: String, length: Int)

    /// Nil when the query isn't a mention. A name counts once there's a
    /// space after it, so "@tea" keeps listing "Tea timer" and "Tea log".
    public init?(query: String, skills: [(id: String, title: String)]) {
        let trimmed = query.drop(while: { $0 == " " })
        guard trimmed.hasPrefix("@") else { return nil }
        let text = trimmed.dropFirst()
        let lowered = text.lowercased()
        let match = skills.filter { skill in
            let title = skill.title.lowercased()
            return !title.isEmpty && lowered.hasPrefix(title + " ")
        }.max { $0.title.count < $1.title.count }
        guard let match else {
            self = .picking(text.trimmingCharacters(in: .whitespaces))
            return
        }
        let rest = text.dropFirst(match.title.count).trimmingCharacters(in: .whitespaces)
        self = .named(id: match.id, rest: rest, length: (query.count - trimmed.count) + 1 + String(text.prefix(match.title.count)).utf16.count)
    }

    /// What picking a skill puts in the field.
    public static func text(for title: String) -> String { "@" + title + " " }

    /// The skills a filter leaves, best first: titles that start with it,
    /// then titles with a word that does, then the rest that contain it.
    public static func filter<Item>(_ items: [Item], by text: String, title: (Item) -> String) -> [Item] {
        let wanted = text.lowercased()
        guard !wanted.isEmpty else { return items }
        func rank(_ item: Item) -> Int? {
            let name = title(item).lowercased()
            if name.hasPrefix(wanted) { return 0 }
            if name.split(separator: " ").contains(where: { $0.hasPrefix(wanted) }) { return 1 }
            return name.contains(wanted) ? 2 : nil
        }
        return items.enumerated().compactMap { index, item in rank(item).map { ($0, index, item) } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
}

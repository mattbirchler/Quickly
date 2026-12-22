import Foundation

/// One command in an app's menu bar.
public struct MenuCommand: Equatable, Sendable {
    public let title: String
    /// The menus it's under, outermost first: ["File", "Export"].
    public let path: [String]
    /// "⇧⌘S", when it has one.
    public let shortcut: String?
    /// Its position in each menu on the way down, for finding it again.
    public let place: [Int]
    private let titleWords: [String]
    private let menuWords: [String]
    private let submenuWords: [String]
    let plain: String

    public init(title: String, path: [String], shortcut: String? = nil, place: [Int] = []) {
        self.title = title
        self.path = path
        self.shortcut = shortcut
        self.place = place
        titleWords = Self.words(title)
        menuWords = path.prefix(1).flatMap(Self.words)
        submenuWords = path.dropFirst().flatMap(Self.words)
        plain = titleWords.joined(separator: " ")
    }

    /// "File › Export   ⇧⌘E"
    public var detail: String { path.joined(separator: " › ") + (shortcut.map { "   " + $0 } ?? "") }

    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// How well it answers to these words, or nil. Every word has to start a
    /// word of the title or of a menu it's under. The menu in the menu bar isn't
    /// enough by itself: "file" would match everything in File.
    func score(_ query: [String]) -> Int? {
        var score = 0, isNarrow = false
        for word in query {
            if titleWords.contains(word) { score += 12; isNarrow = true }
            else if titleWords.contains(where: { $0.hasPrefix(word) }) { score += 8; isNarrow = true }
            else if submenuWords.contains(where: { $0.hasPrefix(word) }) { score += 4; isNarrow = true }
            else if menuWords.contains(where: { $0.hasPrefix(word) }) { score += 3 }
            else { return nil }
        }
        guard isNarrow else { return nil }
        let whole = query.joined(separator: " ")
        if plain == whole { score += 40 } else if plain.hasPrefix(whole) { score += 10 }
        // Shorter names and shallower menus first: Print before Print Setup Options.
        return score * 10 - titleWords.count * 3 - path.count
    }

    /// The best matches, best first. Ties stay in menu order.
    public static func search(_ query: String, in commands: [MenuCommand], limit: Int) -> [MenuCommand] {
        let words = words(query)
        guard !words.isEmpty, limit > 0 else { return [] }
        var found: [(index: Int, score: Int)] = []
        for (index, command) in commands.enumerated() {
            if let score = command.score(words) { found.append((index, score)) }
        }
        found.sort { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
        return found.prefix(limit).map { commands[$0.index] }
    }

    /// True when the query is this command's whole name and long enough to
    /// mean it: "zoom in", but not "notes".
    public func isNamed(_ query: String) -> Bool {
        let words = Self.words(query)
        return words.count >= 2 && plain == words.joined(separator: " ")
    }

    /// Builds "⌃⌥⇧⌘K" from what Accessibility reports.
    /// - Parameter modifiers: 1 is Shift, 2 Option, 4 Control, and 8 means no Command.
    public static func shortcut(character: String?, glyph: Int?, modifiers: Int) -> String? {
        let glyphs = [2: "⇥", 3: "⇤", 4: "⌤", 9: "Space", 10: "⌦", 11: "↩", 23: "⌫", 27: "⎋", 98: "⇞", 100: "←", 101: "→", 102: "↖",
                      104: "↑", 105: "↘", 106: "↓", 107: "⇟"]
        var key = glyph.flatMap { glyphs[$0] ?? ((111...122).contains($0) ? "F\($0 - 110)" : nil) }
        if key == nil, let character, let first = character.unicodeScalars.first, first.value > 32, first.value != 127, first.value < 0xF700 {
            key = character.uppercased()
        }
        guard let key else { return nil }
        var text = ""
        if modifiers & 4 != 0 { text += "⌃" }
        if modifiers & 2 != 0 { text += "⌥" }
        if modifiers & 1 != 0 { text += "⇧" }
        if modifiers & 8 == 0 { text += "⌘" }
        return text + key
    }
}

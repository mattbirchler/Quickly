import Foundation

/// What people type for an emoji that its Unicode name and keywords don't have.
enum EmojiWords {
    /// Whole searches, folded, and the emoji they mean, best first.
    static let aliases: [String: [String]] = [
        // Places
        "uk": ["🇬🇧"], "gb": ["🇬🇧"], "britain": ["🇬🇧"], "great britain": ["🇬🇧"], "england": ["🏴󠁧󠁢󠁥󠁮󠁧󠁿", "🇬🇧"],
        "usa": ["🇺🇸"], "america": ["🇺🇸"], "holland": ["🇳🇱"], "korea": ["🇰🇷"], "uae": ["🇦🇪"], "europe": ["🇪🇺"],
        // Work
        "ship it": ["🚀", "🚢"], "shipit": ["🚀", "🚢"], "ship": ["🚀", "🚢"], "deploy": ["🚀"], "release": ["🚀", "🎉"],
        "lgtm": ["👍", "✅"], "approve": ["✅", "👍"], "approved": ["✅", "👍"], "wip": ["🚧"], "todo": ["📝", "☑️"],
        "ai": ["🤖", "✨"], "podcast": ["🎙️", "🎧"],
        // Feelings
        "congrats": ["🎉", "👏", "🥳"], "congratulations": ["🎉", "👏", "🥳"], "cheers": ["🍻", "🥂"], "new year": ["🎆", "🥂", "🎉"],
        "thank you": ["🙏"], "thx": ["🙏"], "ty": ["🙏"], "phew": ["😮‍💨", "😅"], "whew": ["😮‍💨", "😅"],
        "yikes": ["😬"], "cringe": ["😬", "😖"], "side eye": ["🙄", "👀", "🫤"], "chef kiss": ["🤌", "😘"], "chefs kiss": ["🤌", "😘"],
        "idk": ["🤷"], "smh": ["🤦"], "fml": ["🫠", "😩"],
    ]

    /// Faces and arrows typed with the keyboard.
    static let typed: [String: String] = [
        ":)": "🙂", ":-)": "🙂", "(:": "🙃", ":d": "😄", ":-d": "😄", ":(": "🙁", ":-(": "🙁", ":'(": "😢", ";)": "😉", ";-)": "😉",
        ":p": "😛", ";p": "😜", ":o": "😮", ":/": "😕", ":|": "😐", ":*": "😘", "b)": "😎", "xd": "😆",
        "<3": "❤️", "</3": "💔", "->": "➡️", "<-": "⬅️", "<->": "↔️", "=>": "➡️", "!!": "‼️", "!?": "⁉️", "^": "⬆️",
    ]

    /// A word without its ending: "celebrating" is "celebrat", which begins
    /// "celebrate" and "celebration".
    static func stem(_ word: String) -> String {
        guard word.count >= 6 else { return word }
        for ending in ["ing", "ers", "er", "ed", "es", "s"] where word.hasSuffix(ending) { return String(word.dropLast(ending.count)) }
        return word
    }

    /// Which letters a word has, a bit for each, for ruling most words out
    /// without comparing them.
    static func letters(_ word: some Sequence<UInt8>) -> UInt32 {
        word.reduce(0) { $0 | 1 << UInt32($1 & 31) }
    }

    /// Letters added, dropped, changed or swapped to turn one word into the
    /// other, or nil when it's more than `limit`.
    static func distance(_ a: [UInt8], _ b: [UInt8], limit: Int) -> Int? {
        guard abs(a.count - b.count) <= limit else { return nil }
        var before = [Int](), last = Array(0...b.count)
        for i in 0..<a.count {
            var row = [i + 1]
            row.reserveCapacity(b.count + 1)
            var least = i + 1
            for j in 0..<b.count {
                var cost = min(last[j + 1] + 1, row[j] + 1, last[j] + (a[i] == b[j] ? 0 : 1))
                if i > 0, j > 0, a[i] == b[j - 1], a[i - 1] == b[j] { cost = min(cost, before[j - 1] + 1) }
                row.append(cost)
                least = min(least, cost)
            }
            if least > limit { return nil }
            before = last
            last = row
        }
        return last[b.count] <= limit ? last[b.count] : nil
    }
}

/// What a search found, and what it really looked for when that isn't what
/// was typed.
public struct EmojiMatches: Equatable, Sendable {
    /// Positions in `EmojiIndex.all`, best first.
    public var items: [Int]
    /// "rocket" for "rokcet". Nil when it searched for what was typed.
    public var showing: String?

    public init(items: [Int], showing: String? = nil) {
        self.items = items
        self.showing = showing
    }
}

/// One stretch of the picker when nothing is typed.
public struct EmojiSection: Equatable, Sendable {
    public enum Kind: Int, CaseIterable, Sendable {
        case frequent = -1, smileys, people, nature, food, travel, activities, objects, symbols, flags

        public var title: String {
            switch self {
            case .frequent: "Frequently used"
            case .smileys: "Smileys"
            case .people: "People"
            case .nature: "Animals and nature"
            case .food: "Food and drink"
            case .travel: "Travel and places"
            case .activities: "Activities"
            case .objects: "Objects"
            case .symbols: "Symbols"
            case .flags: "Flags"
            }
        }
    }

    public let kind: Kind
    /// Positions in `EmojiIndex.all`.
    public let items: [Int]
}

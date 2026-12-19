import Foundation

/// One emoji, with the words that find it.
public struct Emoji: Sendable, Equatable {
    /// The emoji in its default (yellow) form.
    public let character: String
    /// The Unicode CLDR name, such as "party popper".
    public let name: String
    public let keywords: [String]
    /// 0 is Smileys & Emotion, through 8 for Flags.
    public let group: Int
    /// The Emoji version that added it, for skipping ones this Mac can't draw.
    public let version: Double
    /// Light through dark, or empty when the emoji has no skin tones.
    public let tones: [String]
    /// Where it ranks among commonly used emoji: 1 is the most used, 0 is unranked.
    public let rank: Int

    public init(character: String, name: String, keywords: [String] = [], group: Int = 0, version: Double = 1,
                tones: [String] = [], rank: Int = 0) {
        self.character = character
        self.name = name
        self.keywords = keywords
        self.group = group
        self.version = version
        self.tones = tones
        self.rank = rank
    }

    public var hasTones: Bool { tones.count == 5 }

    /// - Parameter tone: 0 for the default, 1 (light) through 5 (dark).
    public func with(tone: Int) -> String {
        hasTones && (1...5).contains(tone) ? tones[tone - 1] : character
    }
}

/// Every emoji, searchable by name and keyword.
///
/// The words live in one block of bytes, so a search is a single pass over
/// memory with no allocation per emoji: about 1,900 emoji and 25,000 words.
public struct EmojiIndex: Sendable {
    public let all: [Emoji]

    private struct Word {
        var start: Int32
        var length: UInt8
        var isKeyword: Bool
    }

    private let bytes: ContiguousArray<UInt8>
    private let words: ContiguousArray<Word>
    /// For emoji `i`, its words are `words[wordStart[i]..<wordStart[i + 1]]`.
    private let wordStart: ContiguousArray<Int32>
    private let foldedNames: [String]
    /// Points an emoji gets before any matching: more for a short name
    /// (the typed word is more of it) and for being commonly used.
    private let head: ContiguousArray<Int32>

    public init(_ emoji: [Emoji]) {
        all = emoji
        var bytes = ContiguousArray<UInt8>()
        var words = ContiguousArray<Word>()
        var wordStart = ContiguousArray<Int32>()
        var foldedNames: [String] = []
        var head = ContiguousArray<Int32>()
        for item in emoji {
            wordStart.append(Int32(words.count))
            let name = Self.fold(item.name)
            foldedNames.append(name)
            let nameWords = Self.split(name)
            for word in nameWords {
                words.append(Word(start: Int32(bytes.count), length: UInt8(min(word.utf8.count, 255)), isKeyword: false))
                bytes.append(contentsOf: word.utf8.prefix(255))
            }
            let popularity = item.rank > 0 ? max(0, 40 - item.rank * 40 / 160) : 0
            head.append(Int32(24 / max(1, nameWords.count) + popularity))
            for keyword in item.keywords {
                for word in Self.split(Self.fold(keyword)) {
                    words.append(Word(start: Int32(bytes.count), length: UInt8(min(word.utf8.count, 255)), isKeyword: true))
                    bytes.append(contentsOf: word.utf8.prefix(255))
                }
            }
        }
        wordStart.append(Int32(words.count))
        self.bytes = bytes
        self.words = words
        self.wordStart = wordStart
        self.foldedNames = foldedNames
        self.head = head
    }

    /// Reads the bundled table: emoji, name, keywords, group, version, skin
    /// tones and rank, tab separated, one emoji per line.
    ///
    /// - Parameter canDraw: asked once per Emoji version, with one emoji from
    ///   it, so versions newer than this Mac's emoji font are left out.
    public init(table: String, canDraw: (String) -> Bool = { _ in true }) {
        var drawable: [Double: Bool] = [:]
        var emoji: [Emoji] = []
        emoji.reserveCapacity(2_000)
        for line in table.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 6, let group = Int(fields[3]), let version = Double(fields[4]) else { continue }
            let character = String(fields[0])
            if drawable[version] == nil { drawable[version] = canDraw(character) }
            guard drawable[version] == true else { continue }
            emoji.append(Emoji(character: character, name: String(fields[1]),
                               keywords: fields[2].split(separator: "|").map(String.init),
                               group: group, version: version,
                               tones: fields[5].split(separator: " ").map(String.init),
                               rank: fields.count > 6 ? Int(fields[6]) ?? 0 : 0))
        }
        self.init(emoji)
    }

    /// The emoji matching every word of the query, best first, as indexes
    /// into `all`. An empty query gives the ones picked before (most used
    /// first), then everything in Unicode's order.
    ///
    /// - Parameter boost: extra points for an emoji, from how often it's picked.
    public func search(_ query: String, limit: Int = .max, boost: (String) -> Int = { _ in 0 }) -> [Int] {
        let folded = Self.fold(query)
        let tokens = Self.split(folded).map { Array($0.utf8) }
        guard !tokens.isEmpty else {
            let used = all.indices.compactMap { index -> (Int, Int)? in
                let points = boost(all[index].character)
                return points > 0 ? (index, points) : nil
            }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.0)
            let usedSet = Set(used)
            return Array((used + all.indices.filter { !usedSet.contains($0) }).prefix(limit))
        }

        var hits: [(index: Int, score: Int)] = []
        bytes.withUnsafeBufferPointer { bytes in
            for index in all.indices {
                var total = 0
                for token in tokens {
                    var best = 0
                    for w in Int(wordStart[index])..<Int(wordStart[index + 1]) {
                        let word = words[w]
                        let length = Int(word.length)
                        guard length >= token.count, bytes[Int(word.start)] == token[0] || token.count >= 3 else { continue }
                        let score = Self.score(token, in: UnsafeBufferPointer(rebasing: bytes[Int(word.start)..<Int(word.start) + length]),
                                               isKeyword: word.isKeyword)
                        if score > best { best = score }
                    }
                    guard best > 0 else {
                        total = 0
                        break
                    }
                    total += best
                }
                guard total > 0 else { continue }
                total += Int(head[index])
                if foldedNames[index] == folded { total += 60 }
                hits.append((index, total + boost(all[index].character)))
            }
        }
        // Ties go to Unicode's order, which puts faces and hands first.
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        return hits.prefix(limit).map(\.index)
    }

    /// How well one query word matches one of an emoji's words.
    private static func score(_ token: [UInt8], in word: UnsafeBufferPointer<UInt8>, isKeyword: Bool) -> Int {
        var isPrefix = true
        for i in token.indices where word[i] != token[i] {
            isPrefix = false
            break
        }
        if isPrefix {
            let exact = word.count == token.count
            // Shorter words are closer to what was typed.
            let extra = min(word.count - token.count, 10)
            if isKeyword { return exact ? 60 : 40 - extra }
            return exact ? 100 : 75 - extra
        }
        // Inside a word of the name, such as "berry" in "strawberry".
        guard !isKeyword, token.count >= 3, word.count > token.count else { return 0 }
        for start in 1...(word.count - token.count) {
            var found = true
            for i in token.indices where word[start + i] != token[i] {
                found = false
                break
            }
            if found { return 15 }
        }
        return 0
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Words are runs of letters, digits and "+" (so "+1" finds 👍).
    private static func split(_ text: String) -> [Substring] {
        text.split { !($0.isLetter || $0.isNumber || $0 == "+") }
    }
}

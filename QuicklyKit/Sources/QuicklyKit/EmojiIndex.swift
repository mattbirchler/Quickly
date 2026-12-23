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
    /// The person, woman and man of one emoji, by the position of each. The
    /// picker gives them one cell between them.
    private let families: [[Int]]
    private let familyOf: ContiguousArray<Int32>
    private let positions: [String: Int]
    /// Every word, for finding the one a typo meant, with how many emoji have it.
    private let vocabulary: [(word: [UInt8], letters: UInt32, uses: Int)]
    private let knownWords: Set<String>
    /// Names and keywords of more than one word, with no spaces: "thumbsup".
    private let joinedNames: [(name: [UInt8], position: Int)]
    private let joinedKeywords: [String: [Int]]
    private let sections: [EmojiSection]

    public init(_ emoji: [Emoji]) {
        all = emoji
        var bytes = ContiguousArray<UInt8>()
        var words = ContiguousArray<Word>()
        var wordStart = ContiguousArray<Int32>()
        var foldedNames: [String] = []
        var head = ContiguousArray<Int32>()
        var uses: [String: Int] = [:]
        var joinedNames: [(name: [UInt8], position: Int)] = []
        var joinedKeywords: [String: [Int]] = [:]
        var families: [[Int]] = []
        var familyOf = ContiguousArray<Int32>()
        var familyNamed: [String: Int] = [:]
        for (position, item) in emoji.enumerated() {
            let shared = item.group == EmojiSection.Kind.people.rawValue ? Self.withoutGender(item.character) : item.character
            if let family = familyNamed[shared] {
                families[family].append(position)
                familyOf.append(Int32(family))
            } else {
                familyNamed[shared] = families.count
                familyOf.append(Int32(families.count))
                families.append([position])
            }
            wordStart.append(Int32(words.count))
            let name = Self.fold(item.name)
            foldedNames.append(name)
            let nameWords = Self.split(name)
            if nameWords.count > 1 { joinedNames.append((Array(nameWords.joined().utf8), position)) }
            for word in nameWords {
                uses[String(word), default: 0] += 1
                words.append(Word(start: Int32(bytes.count), length: UInt8(min(word.utf8.count, 255)), isKeyword: false))
                bytes.append(contentsOf: word.utf8.prefix(255))
            }
            let popularity = item.rank > 0 ? max(0, 40 - item.rank * 40 / 160) : 0
            head.append(Int32(24 / max(1, nameWords.count) + popularity))
            for keyword in item.keywords {
                let keywordWords = Self.split(Self.fold(keyword))
                if keywordWords.count > 1 { joinedKeywords[keywordWords.joined(), default: []].append(position) }
                for word in keywordWords {
                    uses[String(word), default: 0] += 1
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
        // The one that says "person" leads. Some are listed after the man.
        for index in families.indices where families[index].count > 1 {
            let leader = families[index].firstIndex { !Self.hasGender(emoji[$0].character) } ?? 0
            families[index].insert(families[index].remove(at: leader), at: 0)
        }
        self.families = families
        self.familyOf = familyOf
        positions = Dictionary(emoji.enumerated().map { ($1.character, $0) }, uniquingKeysWith: { first, _ in first })
        vocabulary = uses.filter { $0.key.utf8.count >= 3 }.map { (Array($0.key.utf8), EmojiWords.letters($0.key.utf8), $0.value) }
        knownWords = Set(uses.keys)
        self.joinedNames = joinedNames
        self.joinedKeywords = joinedKeywords
        let byGroup = Dictionary(grouping: families.map { $0[0] }.sorted(), by: { emoji[$0].group })
        sections = EmojiSection.Kind.allCases.compactMap { kind in byGroup[kind.rawValue].map { EmojiSection(kind: kind, items: $0) } }
    }

    /// "Man shrugging" and "person shrugging" come out the same.
    private static func withoutGender(_ character: String) -> String {
        var scalars = Array(character.unicodeScalars)
        if scalars.count > 1, scalars[1].value == 0x200D, scalars[0].value == 0x1F468 || scalars[0].value == 0x1F469 { scalars[0] = "\u{1F9D1}" }
        var kept = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let next = index + 1 < scalars.count ? scalars[index + 1].value : 0
            if scalars[index].value == 0x200D, next == 0x2640 || next == 0x2642 {
                index += 2
                continue
            }
            if scalars[index].value != 0xFE0F { kept.append(scalars[index]) }
            index += 1
        }
        return String(kept)
    }

    private static func hasGender(_ character: String) -> Bool {
        character.unicodeScalars.contains { [0x1F468, 0x1F469, 0x2640, 0x2642].contains($0.value) }
    }

    /// The person, woman and man of an emoji, or only itself.
    public func family(of position: Int) -> [Int] { families[Int(familyOf[position])] }

    // MARK: Browsing

    /// The picker with nothing typed: the ones picked most, exactly as they
    /// were picked, then every group with one cell for each family.
    public func browse(frequent limit: Int = 20, boost: (String) -> Int) -> [EmojiSection] {
        let used = all.indices.compactMap { index -> (Int, Int)? in
            let points = boost(all[index].character)
            return points > 0 ? (index, points) : nil
        }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(limit).map(\.0)
        return (used.isEmpty ? [] : [EmojiSection(kind: .frequent, items: used)]) + sections
    }

    // MARK: Looking something up

    /// The picker's search: what `search` finds, with one cell for each
    /// family and the words people use that Unicode doesn't. Only when that
    /// comes back empty does it try words run together, other endings, and
    /// then the nearest spelling.
    ///
    /// - Parameter afterColon: the search came after a ":" in the launcher,
    ///   which may be the eyes of a face like ":)".
    public func lookUp(_ query: String, afterColon: Bool = false, boost: (String) -> Int = { _ in 0 }) -> EmojiMatches {
        let raw = query.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "’", with: "'")
        let typed = (afterColon ? EmojiWords.typed[":" + raw] : nil) ?? EmojiWords.typed[raw]
        let face = typed.flatMap { positions[$0] }
        // ":d" may be on its way to ":dog". ":)" isn't on its way anywhere.
        if let face, raw.last?.isLetter != true { return EmojiMatches(items: [face]) }

        let words = Self.split(Self.fold(raw)).map(String.init)
        guard !words.isEmpty else { return EmojiMatches(items: []) }
        let folded = words.joined(separator: " ")
        // Above any match on the name, and below something picked for this
        // search a few times.
        let meant = (EmojiWords.aliases[folded] ?? []).enumerated().compactMap { offset, character in
            positions[character].map { (index: $0, score: 220 - offset * 5 + boost(character)) }
        }
        var found = hits(folded, boost: boost)
        if !meant.isEmpty {
            let named = Set(meant.map(\.index))
            found = Self.ranked(meant + found.filter { !named.contains($0.index) })
        }
        if let face { found.removeAll { $0.index == face }; found.insert((face, .max), at: 0) }
        if !found.isEmpty { return EmojiMatches(items: gathered(found, boost: boost)) }

        let joined = words.joined()
        if joined.utf8.count >= 4 {
            let bytes = Array(joined.utf8)
            let named = joinedNames.filter { $0.name.starts(with: bytes) }.map(\.position)
            let together = Set(named + (joinedKeywords[joined] ?? [])).sorted()
            if let first = together.first {
                return EmojiMatches(items: gathered(together.map { ($0, 0) }, boost: boost), showing: all[first].name)
            }
        }
        let stems = words.map(EmojiWords.stem)
        if stems != words {
            let hits = hits(stems.joined(separator: " "), boost: boost)
            if !hits.isEmpty { return EmojiMatches(items: gathered(hits, boost: boost)) }
        }
        let corrected = words.map { knownWords.contains($0) ? $0 : nearest(to: $0) ?? $0 }
        guard corrected != words else { return EmojiMatches(items: []) }
        let text = corrected.joined(separator: " ")
        let hits = hits(text, boost: boost)
        return hits.isEmpty ? EmojiMatches(items: []) : EmojiMatches(items: gathered(hits, boost: boost), showing: text)
    }

    /// One position for each family, where its best member ranked: the one
    /// picked before, else the person, else whichever was asked for by name.
    private func gathered(_ hits: [(index: Int, score: Int)], boost: (String) -> Int) -> [Int] {
        let found = Set(hits.map(\.index))
        var seen = Set<Int32>()
        return hits.compactMap { hit in
            guard seen.insert(familyOf[hit.index]).inserted else { return nil }
            let family = family(of: hit.index).filter(found.contains)
            guard family.count > 1 else { return hit.index }
            let favorite = family.map { ($0, boost(all[$0].character)) }.max { $0.1 < $1.1 }
            if let favorite, favorite.1 > 0 { return favorite.0 }
            return family[0]
        }
    }

    /// The known word a typo most likely meant.
    private func nearest(to word: String) -> String? {
        let typed = Array(word.utf8.prefix(64))
        guard typed.count >= 4 else { return nil }
        let limit = typed.count >= 7 ? 2 : 1
        var best: (word: [UInt8], points: Int)?
        let letters = EmojiWords.letters(typed)
        for (known, itsLetters, uses) in vocabulary {
            // One change adds at most one letter and drops at most one.
            guard abs(known.count - typed.count) <= limit, (letters & ~itsLetters).nonzeroBitCount <= limit,
                  (itsLetters & ~letters).nonzeroBitCount <= limit else { continue }
            guard let distance = EmojiWords.distance(typed, known, limit: limit) else { continue }
            // Typos rarely change the first letter, and common words are likelier.
            let points = distance * 1_000 + (known[0] == typed[0] ? 0 : 500) - min(uses, 99)
            if best == nil || points < best!.points || (points == best!.points && known.lexicographicallyPrecedes(best!.word)) { best = (known, points) }
        }
        return best.flatMap { String(bytes: $0.word, encoding: .utf8) }
    }

    /// An emoji's keywords for showing under its name, with the ones that
    /// matched the search first.
    public func keywords(of position: Int, matching query: String, limit: Int = 7) -> [(word: String, isMatch: Bool)] {
        let typed = Self.split(Self.fold(query))
        let words = all[position].keywords.map { keyword in
            (word: keyword, isMatch: !typed.isEmpty && Self.split(Self.fold(keyword)).contains { word in typed.contains { word.hasPrefix($0) } })
        }
        return Array((words.filter(\.isMatch) + words.filter { !$0.isMatch }).prefix(limit))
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
        guard !Self.split(query).isEmpty else {
            let used = all.indices.compactMap { index -> (Int, Int)? in
                let points = boost(all[index].character)
                return points > 0 ? (index, points) : nil
            }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.0)
            let usedSet = Set(used)
            return Array((used + all.indices.filter { !usedSet.contains($0) }).prefix(limit))
        }
        return hits(query, boost: boost).prefix(limit).map(\.index)
    }

    private func hits(_ query: String, boost: (String) -> Int) -> [(index: Int, score: Int)] {
        let folded = Self.fold(query)
        let tokens = Self.split(folded).map { Array($0.utf8) }
        guard !tokens.isEmpty else { return [] }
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
        return Self.ranked(hits)
    }

    /// Ties go to Unicode's order, which puts faces and hands first.
    private static func ranked(_ hits: [(index: Int, score: Int)]) -> [(index: Int, score: Int)] {
        hits.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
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

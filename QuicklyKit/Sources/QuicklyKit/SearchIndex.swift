import Foundation

/// One thing the launcher can find: an app, a System Settings pane or a well-known folder.
public struct SearchItem: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case app
        case settingsPane
        case folder
    }

    /// Stable across launches, such as "app:com.apple.Safari". Frecency is
    /// stored under it.
    public let id: String
    public let kind: Kind
    public let title: String
    /// What opens it: the app bundle, or a System Settings link.
    public let url: URL
    public let bundleID: String?
    /// The file whose icon to show.
    public let iconPath: String?
    /// Other names it answers to (bundle name, acronym, keywords).
    public let aliases: [String]

    public init(id: String, kind: Kind, title: String, url: URL, bundleID: String? = nil,
                iconPath: String? = nil, aliases: [String] = []) {
        self.id = id
        self.kind = kind
        self.title = title
        self.url = url
        self.bundleID = bundleID
        self.iconPath = iconPath
        self.aliases = aliases
    }
}

/// A search result: an item, how well it matched, and which characters of
/// its title to highlight.
public struct SearchHit: Sendable {
    public let item: SearchItem
    public let score: Int
    /// UTF-16 offsets into `item.title`. Empty when the match was on an alias.
    public let titleMatches: [Int]
}

/// Every item the launcher can find, prepared for matching. Searching is
/// synchronous and takes well under a millisecond for a few hundred items,
/// so it runs on the main thread inside the keystroke.
public final class SearchIndex {
    private struct Entry {
        let item: SearchItem
        let title: SearchKey
        let aliases: [SearchKey]
    }

    private var entries: [Entry] = []
    private let matcher = FuzzyMatcher()
    private var scored: [(index: Int, score: Int, onTitle: Bool)] = []

    public init() {}

    public var count: Int { entries.count }
    public var items: [SearchItem] { entries.map(\.item) }

    public func item(id: String) -> SearchItem? {
        entries.first { $0.item.id == id }?.item
    }

    public func replace(with items: [SearchItem]) {
        entries = items.map { item in
            Entry(item: item, title: SearchKey(item.title), aliases: item.aliases.map(SearchKey.init))
        }
        scored.reserveCapacity(entries.count)
    }

    /// The best matches for a query, best first.
    /// - Parameters:
    ///   - boost: extra points for an item, from frecency and what's running.
    public func search(_ query: String, limit: Int = 8, boost: (SearchItem) -> Int = { _ in 0 }) -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        var folded = FuzzyMatcher.fold(trimmed)
        rank(folded)
        if scored.isEmpty, folded.contains(0x20) {
            // "vs code" should still find "Visual Studio Code".
            folded.removeAll { $0 == 0x20 }
            rank(folded)
        }
        var isTypo = false
        if scored.isEmpty {
            // Nothing has these letters in this order. Maybe two were swapped, or one is extra or missing.
            folded = FuzzyMatcher.fold(trimmed)
            rankTypos(folded)
            isTypo = true
        }
        guard !scored.isEmpty else { return [] }

        for i in scored.indices {
            scored[i].score += boost(entries[scored[i].index].item)
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return entries[a.index].item.title.count < entries[b.index].item.title.count
        }
        return scored.prefix(limit).map { candidate in
            let entry = entries[candidate.index]
            let matches = candidate.onTitle && !isTypo ? (matcher.positions(folded, in: entry.title) ?? []) : []
            return SearchHit(item: entry.item, score: candidate.score, titleMatches: matches)
        }
    }

    private func rank(_ query: [UInt16]) {
        scored.removeAll(keepingCapacity: true)
        let m = query.count
        // Below this a match is letters scattered through the middle of
        // words, which is noise in a launcher. One or two letters match
        // anything that has them, so a pick can teach "t" to mean Ghostty.
        let floor = m < 3 ? 0 : 16 * m + 2
        for (index, entry) in entries.enumerated() {
            var best = Int.min
            var onTitle = false
            if let s = matcher.score(query, in: entry.title) {
                best = Self.adjust(s, queryLength: m, key: entry.title)
                onTitle = true
            }
            for alias in entry.aliases {
                guard let s = matcher.score(query, in: alias) else { continue }
                let adjusted = Self.adjust(s, queryLength: m, key: alias) - 4
                if adjusted > best { best = adjusted }
            }
            if best >= floor { scored.append((index, best, onTitle)) }
        }
    }

    /// One slip for a short word, two for a long one. Names are compared from
    /// the start of each of their words, and the first letter has to be right.
    private func rankTypos(_ query: [UInt16]) {
        scored.removeAll(keepingCapacity: true)
        let m = query.count
        guard m >= 4, m <= 24 else { return }
        let allowed = m >= 8 ? 2 : 1
        for (index, entry) in entries.enumerated() {
            var best = Int.max
            for key in [entry.title] + entry.aliases {
                let units = key.units
                for start in units.indices where units[start] == query[0] && (start == 0 || units[start - 1] == 0x20) {
                    for length in (m - 1)...(m + 1) where start + length <= units.count {
                        best = min(best, Self.slips(query, units[start..<(start + length)], atMost: allowed))
                    }
                }
            }
            if best <= allowed { scored.append((index, 8 * m - 20 * best, false)) }
        }
    }

    /// How many letters are wrong, extra, missing or swapped with a
    /// neighbor. Anything over `atMost` comes back as `atMost + 1`.
    static func slips(_ a: [UInt16], _ b: ArraySlice<UInt16>, atMost: Int) -> Int {
        let b = Array(b)
        if abs(a.count - b.count) > atMost { return atMost + 1 }
        var twoBack = [Int](repeating: 0, count: b.count + 1)
        var previous = Array(0...b.count)
        var row = twoBack
        for i in 1...max(1, a.count) where !a.isEmpty {
            row[0] = i
            for j in 1...max(1, b.count) where !b.isEmpty {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], twoBack[j - 2] + 1) }
            }
            (twoBack, previous, row) = (previous, row, twoBack)
        }
        return min(previous[b.count], atMost + 1)
    }

    /// Favors matches that cover more of the name: "notes" should pick Notes
    /// over Stickies Notes Helper.
    private static func adjust(_ score: Int, queryLength: Int, key: SearchKey) -> Int {
        let extra = key.units.count - queryLength
        return score + (extra == 0 ? 12 : 0) - min(extra, 32) / 4
    }
}

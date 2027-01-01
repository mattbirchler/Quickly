import Foundation

/// Short keywords for apps and skills: "v" for the volume skill. Frecency
/// learns habits; an alias is a promise that never drifts.
public struct Aliases: Codable, Equatable, Sendable {
    /// Alias by target id ("app:com.apple.Safari", "skill:tea-timer").
    public private(set) var byTarget: [String: String]

    /// Words the launcher already gives a meaning to.
    public static let reserved: Set<String> = ["quit", "restart", "relaunch", "api", "apis", "theme", "activity", "builds",
                                               "skills", "doctor", "health", "connections", "usage", "stats"]

    public init(_ byTarget: [String: String] = [:]) {
        self.byTarget = byTarget
    }

    public init(from decoder: Decoder) throws {
        byTarget = try decoder.singleValueContainer().decode([String: String].self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(byTarget)
    }

    public static func normalize(_ text: String) -> String {
        text.lowercased().trimmingCharacters(in: .whitespaces)
    }

    public func alias(for target: String) -> String? { byTarget[target] }

    public func target(for word: String) -> String? {
        let word = Self.normalize(word)
        guard !word.isEmpty else { return nil }
        return byTarget.first { $0.value == word }?.key
    }

    /// The target whose alias starts the query, and whatever follows it:
    /// "v 30" is the volume skill with "30".
    public func resolve(_ query: String) -> (target: String, rest: String)? {
        let parts = query.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first, let target = target(for: String(first)) else { return nil }
        return (target, parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : "")
    }

    /// Sets or, with an empty alias, clears. Returns what's wrong with the
    /// alias in plain words, or nil when it was saved.
    public mutating func set(_ alias: String, for target: String) -> String? {
        let word = Self.normalize(alias)
        if word.isEmpty {
            byTarget[target] = nil
            return nil
        }
        let allowed = CharacterSet.lowercaseLetters.union(.decimalDigits).union(CharacterSet(charactersIn: "-_"))
        guard word.count <= 16, word.unicodeScalars.allSatisfy(allowed.contains) else {
            return "Use up to 16 letters or digits, with no spaces."
        }
        if Self.reserved.contains(word) { return "Quickly already uses “\(word)”." }
        if let other = self.target(for: word), other != target { return "“\(word)” is already an alias." }
        byTarget[target] = word
        return nil
    }

    public mutating func remove(_ target: String) {
        byTarget[target] = nil
    }
}

/// Somewhere to send a query when nothing on this Mac matches it, or,
/// without {query} in its address, a quicklink: a page, a folder or an app
/// link found by name like anything else.
public struct Fallback: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case spotlight, web }

    public var id: UUID
    public var kind: Kind
    public var title: String
    /// An address, with {query} where the words go. A quicklink has no {query},
    /// and can also be a folder ("~/Projects") or an app's own link ("things:///add").
    public var template: String
    /// Typed first to use this fallback directly: "gh quickly".
    public var keyword: String
    public var enabled: Bool

    public init(id: UUID = UUID(), kind: Kind = .web, title: String, template: String = "", keyword: String = "", enabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.title = title
        self.template = template
        self.keyword = keyword
        self.enabled = enabled
    }

    public static let defaults: [Fallback] = [
        Fallback(kind: .spotlight, title: "Search with Spotlight"),
        Fallback(title: "Search Google", template: "https://www.google.com/search?q={query}", keyword: "g"),
        Fallback(title: "Search Wikipedia", template: "https://en.wikipedia.org/wiki/Special:Search?search={query}", keyword: "w"),
        Fallback(title: "Search GitHub", template: "https://github.com/search?q={query}", keyword: "gh"),
        Fallback(title: "Search Maps", template: "https://maps.apple.com/?q={query}", keyword: "maps"),
    ]

    /// Found by name and opened as it is, with nothing to fill in.
    public var isQuicklink: Bool { kind == .web && !template.contains("{query}") }

    /// Nil when the address can't be opened.
    public func url(for query: String) -> URL? {
        guard kind == .web else { return nil }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return Self.target(template.replacingOccurrences(of: "{query}", with: encoded))
    }

    /// A web page, an app's own link, or a folder or file by its path.
    /// Never script: "javascript:" and "data:" run in whatever opens them.
    static func target(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("/") || text.hasPrefix("~/") || text == "~" {
            return URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
        }
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              !["javascript", "data", "vbscript", "file", "blob"].contains(scheme) else { return nil }
        if ["http", "https"].contains(scheme) { return url.host()?.isEmpty == false ? url : nil }
        return text.count > scheme.count + 1 ? url : nil
    }

    public var problem: String? {
        if title.trimmingCharacters(in: .whitespaces).isEmpty { return "Give it a name." }
        if kind == .web, url(for: "test") == nil {
            return isQuicklink ? "Use a web address, a folder’s path, or an app’s link like things:///add."
                : "The address needs to start with https:// or an app’s own scheme."
        }
        if keyword.contains(" ") { return "A keyword is one word." }
        return nil
    }

    /// The quicklink as something the launcher can find. Its keyword is another name for it.
    public var searchItem: SearchItem? {
        guard isQuicklink, enabled, problem == nil, let url = url(for: "") else { return nil }
        return SearchItem(id: "link:" + id.uuidString, kind: .link, title: title.trimmingCharacters(in: .whitespaces), url: url,
                          iconPath: url.isFileURL ? url.path : nil, aliases: keyword.isEmpty ? [] : [keyword])
    }

    /// The fallback whose keyword starts the query, and the words after it.
    public static func keyworded(_ query: String, in list: [Fallback]) -> (fallback: Fallback, rest: String)? {
        let parts = query.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return nil }
        let word = parts[0].lowercased()
        guard let match = list.first(where: { $0.enabled && $0.kind == .web && !$0.isQuicklink && !$0.keyword.isEmpty && $0.keyword.lowercased() == word }) else { return nil }
        return (match, String(parts[1]).trimmingCharacters(in: .whitespaces))
    }
}

/// Things typed into the launcher that found nothing here. It never leaves
/// this Mac. It's the list of what Quickly could learn next.
public struct MissLog: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var text: String
        public var count: Int
        public var last: Date
        public var id: String { text.lowercased() }
    }

    public static let limit = 40
    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    /// Too short to mean anything, or too long to be a search.
    public static func isWorthKeeping(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 3 && trimmed.count <= 120 && !trimmed.hasPrefix(":") && trimmed.contains(where: \.isLetter)
    }

    public mutating func record(_ text: String, at date: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isWorthKeeping(trimmed) else { return }
        if let index = entries.firstIndex(where: { $0.id == trimmed.lowercased() }) {
            var entry = entries.remove(at: index)
            entry.count += 1
            entry.last = date
            entries.insert(entry, at: 0)
        } else {
            // Typing on from an earlier miss ("conv" then "convert heic") keeps the longer one.
            entries.removeAll { trimmed.lowercased().hasPrefix($0.id) && $0.count == 1 }
            entries.insert(Entry(text: trimmed, count: 1, last: date), at: 0)
        }
        entries = Array(entries.prefix(Self.limit))
    }

    public mutating func remove(_ id: String) {
        entries.removeAll { $0.id == id }
    }

    public mutating func clear() {
        entries = []
    }
}

/// How fast the launcher has to be. `make bench` fails when a number
/// crosses its line, so a slowdown is caught the day it lands.
public struct SpeedBudget: Sendable {
    public struct Line: Sendable {
        public var name: String
        public var limitMS: Double
        public var measuredMS: Double
        public var passed: Bool { measuredMS <= limitMS }
    }

    /// One set of timings from the benchmark, in milliseconds.
    public struct Sample: Sendable {
        public var median: Double
        public var p95: Double

        public init(median: Double, p95: Double) {
            self.median = median
            self.p95 = p95
        }
    }

    /// The 95th percentile has to stay inside the targets in the build log.
    /// It moves a lot with whatever else the Mac is doing, so the median,
    /// which doesn't, gets a tighter line of its own: about twice today's.
    public static let show = Sample(median: 30, p95: 50)
    public static let search = Sample(median: 3.5, p95: 16)
    public static let emoji = Sample(median: 2.5, p95: 16)

    public var lines: [Line]
    public var passed: Bool { lines.allSatisfy(\.passed) }

    public init(show: Sample, search: Sample, emoji: Sample) {
        lines = []
        for (name, limit, measured) in [("show", Self.show, show), ("search", Self.search, search), ("emoji", Self.emoji, emoji)] {
            lines.append(Line(name: name + " median", limitMS: limit.median, measuredMS: measured.median))
            lines.append(Line(name: name + " p95", limitMS: limit.p95, measuredMS: measured.p95))
        }
    }

    public var report: String {
        lines.map { line in
            String(format: "%@ %@ %.2f ms (budget %g ms)", line.passed ? "PASS" : "FAIL", line.name, line.measuredMS, line.limitMS)
        }.joined(separator: "\n") + "\n" + (passed ? "BUDGET OK" : "BUDGET EXCEEDED") + "\n"
    }
}

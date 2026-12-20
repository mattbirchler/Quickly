import Foundation

/// Remembers what gets picked, so the app opened most wins ties and a short
/// query like "t" can learn to mean one particular app.
///
/// Counts decay: a pick is worth half as much after `halfLife`.
public struct Frecency: Codable, Sendable, Equatable {
    struct Entry: Codable, Sendable, Equatable {
        var weight: Double
        var at: Date
        /// Old histories only know the most recent pick and a decayed score.
        var count: Int?
    }

    /// How often each item is picked, by item id.
    var items: [String: Entry] = [:]
    /// What was picked for each exact query: query, then item id.
    var queries: [String: [String: Entry]] = [:]

    static let itemHalfLife: TimeInterval = 14 * 86_400
    static let queryHalfLife: TimeInterval = 45 * 86_400
    static let maxQueries = 2_000

    public init() {}

    public mutating func recordPick(_ id: String, query: String, now: Date = Date()) {
        items[id] = Self.bumped(items[id], halfLife: Self.itemHalfLife, now: now)
        let key = Self.normalize(query)
        guard !key.isEmpty else { return }
        queries[key, default: [:]][id] = Self.bumped(queries[key]?[id], halfLife: Self.queryHalfLife, now: now)
        if queries.count > Self.maxQueries { dropOldestQueries() }
    }

    /// Initial running applications and launch notifications can describe
    /// the same process, even across a restart of Quickly.
    @discardableResult
    public mutating func recordLaunch(_ id: String, at date: Date) -> Bool {
        guard items[id].map({ $0.at < date }) ?? true else { return false }
        recordPick(id, query: "", now: date)
        return true
    }

    public func lastOpen(_ id: String) -> Date? { items[id]?.at }
    public func openCount(_ id: String) -> Int { items[id].map { $0.count ?? 1 } ?? 0 }

    /// Points to add to an item's match score for this query.
    public func boost(for id: String, query: String, now: Date = Date()) -> Int {
        var points = 0.0
        if let entry = items[id] {
            // 1 pick is about 8 points, 7 about 24, capped at 36.
            points += min(36, 8 * log2(1 + Self.decayed(entry, halfLife: Self.itemHalfLife, now: now)))
        }
        if let entry = queries[Self.normalize(query)]?[id] {
            // Picking the same thing for the same query twice beats almost
            // any difference in match quality.
            points += min(240, 60 * Self.decayed(entry, halfLife: Self.queryHalfLife, now: now))
        }
        return Int(points.rounded())
    }

    /// A closure for `SearchIndex.search`, with the query's picks looked up once.
    public func booster(query: String, now: Date = Date()) -> (String) -> Int {
        let picks = queries[Self.normalize(query)]
        return { id in
            var points = 0.0
            if let entry = items[id] {
                points += min(36, 8 * log2(1 + Self.decayed(entry, halfLife: Self.itemHalfLife, now: now)))
            }
            if let entry = picks?[id] {
                points += min(240, 60 * Self.decayed(entry, halfLife: Self.queryHalfLife, now: now))
            }
            return Int(points.rounded())
        }
    }

    private static func normalize(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private static func decayed(_ entry: Entry, halfLife: TimeInterval, now: Date) -> Double {
        entry.weight * pow(0.5, max(0, now.timeIntervalSince(entry.at)) / halfLife)
    }

    private static func bumped(_ entry: Entry?, halfLife: TimeInterval, now: Date) -> Entry {
        Entry(weight: (entry.map { decayed($0, halfLife: halfLife, now: now) } ?? 0) + 1, at: now,
              count: (entry?.count ?? (entry == nil ? 0 : 1)) + 1)
    }

    private mutating func dropOldestQueries() {
        let newest = queries.mapValues { $0.values.map(\.at).max() ?? .distantPast }
        let keep = Set(newest.sorted { $0.value > $1.value }.prefix(Self.maxQueries * 3 / 4).map(\.key))
        queries = queries.filter { keep.contains($0.key) }
    }
}

/// Keeps a `Frecency` in a JSON file. Reads once at launch; writes happen off
/// the main thread, a moment after the last change.
public final class FrecencyFile: @unchecked Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "quickly.frecency", qos: .utility)
    private var pending: DispatchWorkItem?

    public init(url: URL) {
        self.url = url
    }

    public func load() -> Frecency {
        guard let data = try? Data(contentsOf: url) else { return Frecency() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode(Frecency.self, from: data)) ?? Frecency()
    }

    public func save(_ frecency: Frecency) {
        queue.async { [self] in
            pending?.cancel()
            let work = DispatchWorkItem { [url] in
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .secondsSince1970
                guard let data = try? encoder.encode(frecency) else { return }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
            pending = work
            queue.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }
}

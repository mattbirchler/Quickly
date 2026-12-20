import Foundation

/// User choices are stored separately from the catalog. Only stable IDs persist,
/// so a renamed skill or a moved application keeps its place.
public struct LauncherHome: Codable, Equatable, Sendable {
    public enum Source: String, CaseIterable, Codable, Sendable {
        case pinned, recent, frequent, installed

        public var title: String {
            switch self {
            case .pinned: "Pinned"
            case .recent: "Recently opened"
            case .frequent: "Most used"
            case .installed: "Recently added"
            }
        }
    }

    public struct Section: Codable, Equatable, Sendable, Identifiable {
        public let id: Source
        public var enabled: Bool
        public var limit: Int
        public var list: Bool

        public init(_ source: Source) {
            id = source
            enabled = source == .pinned || source == .recent
            limit = 6
            list = false
        }
    }

    public var enabled = true
    public var sections = Source.allCases.map(Section.init)
    public var pins: [String] = []

    public init() {}

    public mutating func togglePin(_ id: String) {
        if pins.contains(id) {
            pins.removeAll { $0 == id }
        } else {
            pins.append(id)
            enabled = true
            if let index = sections.firstIndex(where: { $0.id == .pinned }) {
                sections[index].enabled = true
            }
        }
    }

    public mutating func normalize() {
        var seen = Set<Source>()
        sections = sections.filter { seen.insert($0.id).inserted }
        sections += Source.allCases.filter { !seen.contains($0) }.map(Section.init)
        for index in sections.indices { sections[index].limit = min(6, max(1, sections[index].limit)) }
        var unique = Set<String>()
        pins = pins.filter { unique.insert($0).inserted }
    }

    /// Reserve pins before filling any other section. Earlier enabled app
    /// sections win ties, and later sections backfill to their requested size.
    public func groups(available: Set<String>, rankings: [Source: [String]]) -> [(section: Section, ids: [String])] {
        guard enabled else { return [] }
        let pinned = sections.contains { $0.id == .pinned && $0.enabled } ? pins.filter(available.contains) : []
        var seen = Set(pinned)
        var result: [(Section, [String])] = []
        for section in sections where section.enabled {
            var ids: [String] = []
            if section.id == .pinned {
                ids = pinned
            } else {
                for id in rankings[section.id] ?? [] where available.contains(id) && seen.insert(id).inserted {
                    ids.append(id)
                    if ids.count >= section.limit { break }
                }
            }
            if !ids.isEmpty { result.append((section, ids)) }
        }
        return result
    }

    public static func rankings(apps: [SearchItem], history: Frecency, added: [String: Date]) -> [Source: [String]] {
        let ids = apps.filter { $0.kind == .app }.map(\.id)
        let opened = ids.filter { history.items[$0] != nil }
        func newer(_ a: String, _ b: String) -> Bool {
            let lhs = history.items[a]?.at ?? .distantPast, rhs = history.items[b]?.at ?? .distantPast
            return lhs == rhs ? a < b : lhs > rhs
        }
        let frequent = opened.sorted { a, b in
            let lhs = history.items[a]?.count ?? 1, rhs = history.items[b]?.count ?? 1
            return lhs == rhs ? newer(a, b) : lhs > rhs
        }
        let installed = ids.filter { added[$0] != nil }.sorted { a, b in
            let lhs = added[a] ?? .distantPast, rhs = added[b] ?? .distantPast
            return lhs == rhs ? a < b : lhs > rhs
        }
        return [.recent: opened.sorted(by: newer), .frequent: frequent, .installed: installed]
    }
}

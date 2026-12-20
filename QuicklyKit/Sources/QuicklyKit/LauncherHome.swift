import Foundation

/// User choices are stored separately from the catalog. Only stable IDs persist,
/// so a renamed skill or a moved application keeps its place.
public struct LauncherHome: Codable, Equatable, Sendable {
    public enum Source: String, CaseIterable, Codable, Sendable {
        case pinned, recent, frequent, installed, running, skills, files, events, sites, widgets

        public var title: String {
            switch self {
            case .pinned: "Pinned"
            case .recent: "Recent apps"
            case .frequent: "Most used"
            case .installed: "Recently added"
            case .running: "Running apps"
            case .skills: "Frequent skills"
            case .files: "Modified files"
            case .events: "Upcoming events"
            case .sites: "Recent websites"
            case .widgets: "Widgets"
            }
        }
    }

    public enum Style: String, CaseIterable, Codable, Sendable {
        case strip = "Icon strip", grid = "Grid", compact = "Compact list", buttons = "Buttons", tiles = "Large tiles", widget = "Widget", cards = "Cards"
        public var defaultColumns: Int {
            switch self {
            case .strip: 8
            case .grid: 6
            case .compact: 1
            case .buttons: 2
            case .tiles: 4
            case .widget: 2
            case .cards: 3
            }
        }
        public var maxColumns: Int {
            switch self {
            case .strip: 10
            case .grid: 8
            case .compact: 1
            case .buttons: 4
            case .tiles: 5
            case .widget, .cards: 3
            }
        }
        public var vertical: Bool { self == .grid || self == .tiles || self == .strip }
        public var defaultSize: Int {
            switch self {
            case .strip: 32
            case .grid: 34
            case .compact: 24
            case .buttons: 24
            case .tiles: 46
            case .widget: 28
            case .cards: 48
            }
        }
    }

    public struct Section: Codable, Equatable, Sendable, Identifiable {
        public let id: Source
        public var enabled: Bool
        public var limit: Int
        public var list: Bool // Legacy grid/list preference.
        public var style: Style?
        public var columns: Int?
        public var iconSize: Int?
        public var spacing: Int?
        public var labels: Bool?
        public var heading: Bool?
        public var days: Int?
        public var folder: String?
        public var extensions: String?
        public var browserFile: String?

        public var presentation: Style {
            if let style { return style }
            if list { return .compact }
            switch id {
            case .pinned, .skills: return .cards
            case .events, .widgets: return .widget
            case .files, .sites: return .compact
            default: return .grid
            }
        }
        public var columnCount: Int { min(presentation.maxColumns, max(1, columns ?? presentation.defaultColumns)) }
        public var size: Int {
            let standard = id == .recent && style == nil && !list ? 52 : presentation.defaultSize
            return min(52, max(18, iconSize ?? standard))
        }
        public var gap: Int { min(10, max(0, spacing ?? (presentation == .cards ? 10 : 4))) }
        public var showsLabels: Bool { labels ?? (presentation != .strip) }
        public var showsHeading: Bool { heading ?? true }
        public var windowDays: Int { max(0, min(365, days ?? (id == .events ? 1 : 0))) }
        public var isFeed: Bool { [.files, .events, .sites].contains(id) }

        public mutating func choose(_ style: Style) {
            self.style = style
            columns = nil
            iconSize = nil
            labels = nil
        }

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
    public var widgetIDs: [UUID]?

    public mutating func toggleWidget(_ id: UUID) {
        if widgetIDs?.contains(id) == true {
            widgetIDs?.removeAll { $0 == id }
            return
        }
        widgetIDs = [id] + (widgetIDs ?? [])
        enabled = true
        if let index = sections.firstIndex(where: { $0.id == .widgets }), !sections[index].enabled {
            var section = sections.remove(at: index)
            section.enabled = true
            sections.insert(section, at: 0)
        }
    }

    public init() {}

    /// Only used for new installations. Stored layouts retain their own
    /// source order, enabled sections, limits and explicit style choices.
    public static var veil: Self {
        var home = Self()
        if let recent = home.sections.firstIndex(where: { $0.id == .recent }) {
            var section = home.sections.remove(at: recent)
            section.columns = 7
            section.limit = 7
            home.sections.insert(section, at: 0)
        }
        return home
    }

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
        for index in sections.indices { sections[index].limit = min(24, max(1, sections[index].limit)) }
        var unique = Set<String>()
        pins = pins.filter { unique.insert($0).inserted }
    }

    /// Reserve pins before filling any other section. Earlier enabled app
    /// sections win ties, and later sections backfill to their requested size.
    public func groups(available: Set<String>, rankings: [Source: [String]], hidden: Set<String> = []) -> [(section: Section, ids: [String])] {
        guard enabled else { return [] }
        let available = available.subtracting(hidden)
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

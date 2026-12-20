import AppKit
import Observation
import QuicklyKit

@Observable
final class HomeStore {
    static let shared = HomeStore()
    private static let key = "launcherHome"
    private static let historyKey = "launcherMacUsage"
    private var localHistory = Frecency()
    private var macHistory = Frecency()
    private var datesAdded: [String: Date] = [:]
    private let defaults = UserDefaults.standard
    var useMacHistory: Bool {
        didSet {
            if useMacHistory {
                seedRunningApps()
            } else {
                macHistory = Frecency()
                defaults.removeObject(forKey: Self.historyKey)
            }
            refreshRankings()
            onChange?()
        }
    }
    var layout: LauncherHome {
        didSet {
            if let data = try? JSONEncoder().encode(layout) {
                defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.key)
            }
            // Wait for the caller's inout mutation to finish before reading
            // the new layout on an already open launcher.
            Task { @MainActor [weak self] in self?.onChange?() }
        }
    }
    private(set) var apps: [SearchItem] = []
    private var byID: [String: SearchItem] = [:]
    private var rankings: [LauncherHome.Source: [String]] = [:]
    var openID: UUID?
    var onChange: (() -> Void)?

    private init() {
        let json = defaults.string(forKey: Self.key) ?? ""
        var saved = (try? JSONDecoder().decode(LauncherHome.self, from: Data(json.utf8))) ?? LauncherHome()
        saved.normalize()
        layout = saved
        let data = defaults.data(forKey: Self.historyKey)
        useMacHistory = data != nil
        if let data {
            macHistory = (try? JSONDecoder().decode(Frecency.self, from: data)) ?? Frecency()
            seedRunningApps()
        }
    }

    private func seedRunningApps() {
        for app in NSWorkspace.shared.runningApplications { _ = record(app) }
        saveMacHistory()
    }

    private func record(_ app: NSRunningApplication) -> Bool {
        guard app.activationPolicy == .regular, let bundle = app.bundleIdentifier,
              let date = app.launchDate else { return false }
        return macHistory.recordLaunch("app:" + bundle, at: date)
    }

    func appLaunched(_ app: NSRunningApplication) {
        guard useMacHistory, record(app) else { return }
        saveMacHistory()
        refreshRankings()
        onChange?()
    }

    private func saveMacHistory() {
        if let data = try? JSONEncoder().encode(macHistory) {
            defaults.set(data, forKey: Self.historyKey)
        }
    }

    func setApps(_ installed: [SearchItem], history: Frecency, dates: [String: Date]) {
        apps = installed.filter { $0.bundleID != Bundle.main.bundleIdentifier }
        byID = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
        rank(history: history, dates: dates)
        onChange?()
    }

    func rank(history: Frecency, dates: [String: Date]) {
        localHistory = history
        datesAdded = dates
        refreshRankings()
    }

    private func refreshRankings() {
        rankings = LauncherHome.rankings(apps: apps, history: useMacHistory ? macHistory : localHistory, added: datesAdded)
    }

    func rows(catalog: AppCatalog, skills: [Skill]) -> [LauncherRow] {
        guard layout.enabled else { return [] }
        let skills = Dictionary(skills.map { ("skill:" + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = layout.groups(available: Set(byID.keys).union(skills.keys), rankings: rankings)
        return groups.flatMap { group in
            group.ids.compactMap { id -> LauncherRow? in
                if let app = byID[id] {
                    return LauncherRow(icon: app.iconPath.map { .file($0) } ?? .symbol("app.dashed"),
                                       title: app.title, isRunning: catalog.isRunning(app), action: .open(app), home: group.section)
                }
                if let skill = skills[id] {
                    return LauncherRow(icon: .symbol(skill.manifest.isPanel ? "macwindow" : "bolt.fill"),
                                       title: skill.manifest.title, action: .skill(skill.id), home: group.section)
                }
                return nil
            }
        }
    }
}

extension LauncherRow {
    var pinID: String? {
        switch action {
        case .skill(let id): "skill:" + id
        case .open(let item) where item.kind == .app && item.bundleID != Bundle.main.bundleIdentifier: item.id
        default: nil
        }
    }
}

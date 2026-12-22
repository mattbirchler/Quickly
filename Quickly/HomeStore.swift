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
            changedLayout()
        }
    }
    private(set) var apps: [SearchItem] = []
    private var byID: [String: SearchItem] = [:]
    private var rankings: [LauncherHome.Source: [String]] = [:]
    var openID: UUID?
    var onChange: (() -> Void)?

    private init() {
        let json = defaults.string(forKey: Self.key) ?? ""
        var saved = (try? JSONDecoder().decode(LauncherHome.self, from: Data(json.utf8))) ?? .veil
        saved.normalize()
        layout = saved
        hidden = Set(defaults.stringArray(forKey: "homeHidden") ?? [])
        if let profileData = defaults.data(forKey: "homeProfiles"),
           var stored = try? JSONDecoder().decode([HomeProfile].self, from: profileData) {
            for index in stored.indices { stored[index].layout.normalize() }
            profiles = stored
        }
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
        return macHistory.recordLaunch(itemID(app, bundle: bundle), at: date)
    }

    /// Copies of an app from two Xcodes share a bundle ID, so the path decides.
    private func itemID(_ app: NSRunningApplication, bundle: String) -> String {
        let path = app.bundleURL?.path
        return apps.first { $0.bundleID == bundle && $0.url.path == path }?.id ?? "app:" + bundle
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

    var profiles: [HomeProfile] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(profiles) { defaults.set(data, forKey: "homeProfiles") }
            if !profiles.contains(where: { $0.id == activeID }) { activeID = nil }
            if !profiles.contains(where: { $0.id == editingID }) { editingID = nil }
            changedLayout()
        }
    }
    var hidden: Set<String> = [] {
        didSet {
            defaults.set(Array(hidden), forKey: "homeHidden")
            Task { @MainActor [weak self] in self?.onChange?() }
        }
    }
    var focusID: UUID?
    var editingID: UUID?
    private(set) var activeID: UUID?
    var activeLayout: LauncherHome {
        get { profiles.first { $0.id == activeID }?.layout ?? layout }
        set { setLayout(newValue, id: activeID) }
    }
    var editorLayout: LauncherHome {
        get { profiles.first { $0.id == editingID }?.layout ?? layout }
        set { setLayout(newValue, id: editingID) }
    }
    private func setLayout(_ value: LauncherHome, id: UUID?) {
        if let index = profiles.firstIndex(where: { $0.id == id }) { profiles[index].layout = value }
        else { layout = value }
    }
    func pinWidget(_ id: UUID, in profile: UUID?) {
        var destination = profiles.first { $0.id == profile }?.layout ?? layout
        if destination.widgetIDs?.contains(id) != true {
            destination.toggleWidget(id)
        } else if let index = destination.sections.firstIndex(where: { $0.id == .widgets }) {
            destination.enabled = true
            destination.sections[index].enabled = true
        }
        setLayout(destination, id: profile)
    }

    func addProfile() {
        var number = profiles.count + 1
        while profiles.contains(where: { $0.name == "Layout \(number)" }) { number += 1 }
        let new = HomeProfile(name: "Layout \(number)", layout: editorLayout)
        profiles.append(new)
        editingID = new.id
    }

    func toggleHidden(_ key: String) {
        if hidden.contains(key) { hidden.remove(key) } else { hidden.insert(key) }
    }

    func removePinEverywhere(_ key: String) {
        layout.pins.removeAll { $0 == key }
        for i in profiles.indices where profiles[i].layout.pins.contains(key) {
            profiles[i].layout.pins.removeAll { $0 == key }
        }
    }

    static var displays: [(id: String, title: String)] {
        var choices: [(String, String)] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { continue }
            choices.append((CFUUIDCreateString(nil, uuid) as String, screen.localizedName))
            if CGDisplayIsBuiltin(number.uint32Value) == 0, !choices.contains(where: { $0.0 == "external" }) {
                choices.append(("external", "Any external display"))
            }
        }
        return choices
    }

    /// Resolve once per invocation, so an app that opens behind Quickly can't
    /// change the action under the user's pointer.
    func beginSession() {
        if !profiles.isEmpty {
            let time = Calendar.current.dateComponents([.hour, .minute], from: Date())
            activeID = HomeProfile.resolve(profiles, focus: focusID,
                                           app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                                           displays: Set(Self.displays.map(\.id)),
                                           minute: (time.hour ?? 0) * 60 + (time.minute ?? 0))
        }
        // Never present a previous session’s calendar or history while
        // permissions and available records are being checked again.
        snapshots = [:]
        refreshFeeds()
    }

    private var pendingUpdate: Task<Void, Never>?
    private func changedLayout() {
        pendingUpdate?.cancel()
        pendingUpdate = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            self?.onChange?()
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.refreshFeeds()
        }
    }

    let feeds = HomeFeeds()
    private var feedTask: Task<Void, Never>?
    private var snapshots: [LauncherHome.Source: (LauncherHome.Section, [HomeFeeds.Item])] = [:]
    private(set) var failures: [LauncherHome.Source: String] = [:]

    func refreshFeeds() {
        feedTask?.cancel()
        let layout = activeLayout
        let sources = layout.sections.filter { layout.enabled && $0.enabled && $0.isFeed }
        snapshots = snapshots.filter { sources.contains($0.value.0) }
        failures = [:]
        guard !sources.isEmpty else { return }
        feedTask = Task { [weak self] in
            guard let self else { return }
            for section in sources {
                guard !Task.isCancelled else { return }
                do {
                    let items = try await feeds.load(section)
                    guard !Task.isCancelled else { return }
                    snapshots[section.id] = (section, items)
                } catch {
                    guard !Task.isCancelled else { return }
                    snapshots[section.id] = nil
                    failures[section.id] = "Check access to " + section.id.title.lowercased() + " in Home settings."
                }
            }
            onChange?()
        }
    }

    func rows(catalog: AppCatalog, skills: [Skill]) -> [LauncherRow] {
        // The Mac's own appearance, whatever Quickly is set to.
        let macIsDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let current = activeLayout
        guard current.enabled else { return [] }
        let skills = Dictionary(skills.map { ("skill:" + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var ranks = rankings
        var extra: [String: LauncherRow] = [:]
        var usage: [String: Int] = [:]
        let now = Date()
        for section in current.sections where section.enabled {
            switch section.id {
            case .widgets:
                var keys: [String] = []
                for id in (current.widgetIDs ?? []).prefix(section.limit) {
                    let key = "widget:" + id.uuidString
                    if let row = SkillWidgets.shared.row(for: id) {
                        extra[key] = row
                        keys.append(key)
                    }
                }
                ranks[.widgets] = keys
            case .installed where section.windowDays > 0:
                ranks[.installed] = ranks[.installed]?.filter {
                    guard let date = datesAdded[$0] else { return false }
                    return now.timeIntervalSince(date) <= Double(section.windowDays) * 86400
                }
            case .running:
                ranks[.running] = catalog.runningByPath.values.filter { $0.activationPolicy == .regular }
                    .sorted { ($0.launchDate ?? .distantPast) > ($1.launchDate ?? .distantPast) }
                    .compactMap { app in app.bundleIdentifier.map { itemID(app, bundle: $0) } }
            case .skills:
                usage = skills.mapValues { SkillCenter.shared.usageCount($0.id) }
                ranks[.skills] = usage.filter { $0.value > 0 }.sorted {
                    $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
                }.map(\.key)
            case .files, .sites, .events:
                guard let (source, items) = snapshots[section.id], section == source else { continue }
                var ids: [String] = []
                for item in items {
                    let id: String
                    let row: LauncherRow
                    switch item {
                    case .file(let file):
                        id = "file:" + file.path
                        let url = URL(fileURLWithPath: file.path)
                        let icon = ["png", "jpg", "jpeg", "heic", "webp"].contains(url.pathExtension.lowercased()) ? "photo" : "doc.text"
                        row = LauncherRow(icon: .symbol(icon), title: url.lastPathComponent,
                                          detail: file.modified.formatted(.relative(presentation: .named)), action: .file(file.path))
                    case .website(let site):
                        id = "site:" + site.host
                        row = LauncherRow(icon: .symbol("globe"), title: site.title, detail: site.host, action: .website(site.url))
                    case .event(let key, let event):
                        id = "event:" + key
                        row = LauncherRow(icon: .symbol("calendar"), title: event.title, detail: event.time, action: .event(event))
                    }
                    guard !hidden.contains(id) else { continue }
                    ids.append(id)
                    extra[id] = row
                    if ids.count >= section.limit { break }
                }
                ranks[section.id] = ids
            default: break
            }
        }
        let available = Set(byID.keys).union(skills.keys).union(extra.keys)
        let groups = current.groups(available: available, rankings: ranks, hidden: hidden)
        return groups.flatMap { group in
            group.ids.compactMap { id -> LauncherRow? in
                let section = group.section
                var row: LauncherRow
                if let app = byID[id] {
                    var detail = catalog.isRunning(app) ? "Running" : "Application"
                    let history = useMacHistory ? macHistory : localHistory
                    switch section.id {
                    case .installed:
                        if let date = datesAdded[id] { detail = date.formatted(.relative(presentation: .named)) }
                    case .recent:
                        if let date = history.lastOpen(id) { detail = date.formatted(.relative(presentation: .named)) }
                    case .frequent:
                        let count = history.openCount(id)
                        detail = count == 1 ? "Opened once" : "Opened \(count) times"
                    case .running:
                        if let date = catalog.runningApp(app)?.launchDate {
                            detail = "Since " + date.formatted(date: .omitted, time: .shortened)
                        }
                    default: break
                    }
                    row = LauncherRow(icon: app.iconPath.map { .file($0) } ?? .symbol("app.dashed"),
                                      title: app.title, detail: detail, isRunning: catalog.isRunning(app), action: .open(app))
                } else if let skill = skills[id] {
                    let count = usage[id] ?? 0
                    row = LauncherRow(icon: .symbol(skill.manifest.isPanel ? "macwindow" : "bolt.fill"),
                                      title: skill.manifest.title, detail: section.id == .skills ? (count == 1 ? "1 run" : "\(count) runs") : "Skill", action: .skill(skill.id))
                    if section.presentation == .cards {
                        row.picture = SkillPicture(manifest: skill.manifest, isDark: macIsDark)
                    }
                } else if let item = extra[id] {
                    row = item
                } else { return nil }
                row.home = section
                return row
            }
        }
    }
}

extension LauncherRow {
    var homeKey: String? {
        switch action {
        case .widget(let id): "widget:" + id.uuidString
        case .file(let path): "file:" + path
        case .website(let url): "site:" + (url.host?.lowercased() ?? "")
        case .event(let event): "event:" + event.time + event.title
        default: pinID
        }
    }

    var shortcutID: String? {
        switch action {
        case .skill(let id), .reviewChoice(let id): id
        case .mac(let command): command.id
        default: pinID
        }
    }

    var pinID: String? {
        switch action {
        case .skill(let id), .reviewChoice(let id): "skill:" + id
        case .open(let item) where item.kind == .app && item.bundleID != Bundle.main.bundleIdentifier: item.id
        default: nil
        }
    }
}

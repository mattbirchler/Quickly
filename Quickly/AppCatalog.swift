import AppKit
import QuartzCore
import QuicklyKit

/// Everything the launcher can open, kept current without polling: installed
/// apps (file events), running apps (workspace notifications), settings
/// panes, and what gets picked most.
final class AppCatalog {
    let index = SearchIndex()
    private(set) var running: [String: NSRunningApplication] = [:]
    private(set) var runningByPath: [String: NSRunningApplication] = [:]
    /// Bundle IDs more than one item has, such as Icon Composer from Xcode and
    /// from Xcode-beta. Only the path tells which of those is running.
    private var sharedIDs: Set<String> = []
    private var frecency = Frecency()
    private let frecencyFile: FrecencyFile
    private var stream: FSEventStreamRef?
    private var rescan: DispatchWorkItem?
    private var datesAdded: [String: Date] = [:]
    private var panes: [SearchItem] = []
    private var activationObserver: NSObjectProtocol?

    init(supportFolder: URL) {
        frecencyFile = FrecencyFile(url: supportFolder.appendingPathComponent("frecency.json"))
        frecency = frecencyFile.load()
        observeRunningApps()
        reload(includingPanes: true)
        watchAppFolders()
    }

    // MARK: Searching

    func search(_ query: String, limit: Int) -> [SearchHit] {
        let boost = frecency.booster(query: query)
        return index.search(query, limit: limit) { [self] item in
            // Switching to something already open is the common case.
            boost(item.id) + (isRunning(item) ? 6 : 0)
        }
    }

    func isRunning(_ item: SearchItem) -> Bool {
        knownRunning(item) != nil
    }

    private func knownRunning(_ item: SearchItem) -> NSRunningApplication? {
        guard let id = item.bundleID else { return nil }
        return sharedIDs.contains(id) ? runningByPath[item.url.path] : running[id]
    }

    func runningApp(_ item: SearchItem) -> NSRunningApplication? {
        if let app = knownRunning(item), !app.isTerminated { return app }
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL == item.url && !$0.isTerminated }
    }

    /// Apps that can be quit by name. Quickly has its own command for
    /// itself, and quitting Finder takes the desktop with it.
    var runningNames: [String] {
        running.values.filter { $0.processIdentifier != getpid() && $0.bundleIdentifier != "com.apple.finder" }.compactMap(\.localizedName)
    }

    // MARK: Opening

    func open(_ item: SearchItem, query: String) {
        switch item.kind {
        case .app:
            if DebugCommands.isInstalled { timeActivation(of: item) }
            // Bring it forward right away if it's running. Then ask Launch
            // Services to open it as well, which does what a click in the
            // Dock does: launches it, or gives it a window if it has none.
            if let app = knownRunning(item) {
                app.activate(options: [.activateAllWindows])
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            // Launch Services would settle for the other Xcode's copy if that
            // one is running.
            if let id = item.bundleID, sharedIDs.contains(id), runningApp(item) == nil {
                configuration.createsNewApplicationInstance = true
            }
            NSWorkspace.shared.openApplication(at: item.url, configuration: configuration)
        case .settingsPane, .folder:
            NSWorkspace.shared.open(item.url)
        }
        frecency.recordPick(item.id, query: query)
        switch item.kind {
        case .app: Usage.record(.appOpened, item: item.title)
        case .settingsPane: Usage.record(.settingsPaneOpened, item: item.title)
        // A folder is a file to Usage: the same count Search Files adds to.
        case .folder: Usage.record(.fileOpened)
        }
        frecencyFile.save(frecency)
        if item.kind == .app { HomeStore.shared.rank(history: frecency, dates: datesAdded) }
    }

    /// Logs how long the app takes to come to the front after being picked.
    private func timeActivation(of item: SearchItem) {
        let started = CACurrentMediaTime()
        let wasRunning = isRunning(item)
        let title = item.title, bundleID = item.bundleID
        activationObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == bundleID else { return }
            let ms = (CACurrentMediaTime() - started) * 1000
            MainActor.assumeIsolated {
                DebugCommands.log(String(format: "activate %@ (%@): in front after %.1f ms", title, wasRunning ? "running" : "launched", ms))
            }
        }
    }

    // MARK: Installed apps

    private func reload(includingPanes: Bool) {
        let knownPanes = panes
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let apps = AppScanner.scan()
            let folders = ["/Applications/", NSHomeDirectory() + "/Applications/"]
            var dates: [String: Date] = [:]
            // Apps inside Xcode came with it. They aren't new additions.
            for app in apps where folders.contains(where: { app.url.path.hasPrefix($0) }) && !app.url.path.contains(".app/") {
                dates[app.id] = try? app.url.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate
            }
            let shared = Dictionary(grouping: apps.compactMap(\.bundleID), by: { $0 }).filter { $0.value.count > 1 }
            let panes = includingPanes ? SettingsPanes.scan() : knownPanes
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.panes = panes
                self.datesAdded = dates
                self.sharedIDs = Set(shared.keys)
                ItemShortcuts.shared.syncApps(apps)
                HomeStore.shared.setApps(apps, history: self.frecency, dates: dates)
                let items = apps + panes + CommonFolders.scan()
                if items != self.index.items { self.index.replace(with: items) }
                IconCache.shared.warm(items.compactMap(\.iconPath))
            }
        }
    }

    private func watchAppFolders() {
        let folders = AppScanner.appFolders.map(\.path).filter { FileManager.default.fileExists(atPath: $0) }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        guard let stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let catalog = Unmanaged<AppCatalog>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { catalog.appFoldersChanged() }
        }, &context, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func appFoldersChanged() {
        // Installs touch many files; wait for them to settle.
        rescan?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload(includingPanes: false) }
        rescan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    // MARK: Running apps

    private func observeRunningApps() {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let id = app.bundleIdentifier { running[id] = app }
            if let path = app.bundleURL?.path { runningByPath[path] = app }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier else { return }
            MainActor.assumeIsolated {
                self?.running[id] = app
                if let path = app.bundleURL?.path { self?.runningByPath[path] = app }
                HomeStore.shared.appLaunched(app)
                if !HomeStore.shared.useMacHistory { HomeStore.shared.onChange?() }
            }
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.runningByPath = self.runningByPath.filter { $0.value != app }
                // Another copy with the same ID may still be open.
                self.running[id] = self.runningByPath.values.first { $0.bundleIdentifier == id && $0.activationPolicy == .regular }
                HomeStore.shared.onChange?()
            }
        }
    }
}

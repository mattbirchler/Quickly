import AppKit
import Observation
import QuicklyKit

/// A pin stores the approved skill version and its checked inputs. Returned
/// account data stays in memory. A changed skill cannot run out of sight.
@Observable final class SkillWidgets {
    struct Pin: Identifiable, Codable {
        let id: UUID
        let skillID: String
        let version: String
        let title: String
        let arguments: [String: SkillValue]
    }

    static let shared = SkillWidgets()
    private static let key = "skillWidgets"
    private(set) var pins = (try? JSONDecoder().decode([Pin].self, from: UserDefaults.standard.data(forKey: key) ?? Data())) ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(pins), forKey: Self.key) }
    }
    private var values: [UUID: WidgetSnapshot] = [:]
    private var errors: [UUID: String] = [:]
    private var updated: [UUID: Date] = [:]
    private var loading: [UUID: PanelSession] = [:]
    private var confirming = false

    func confirmPin(_ session: PanelSession) {
        guard let snapshot = session.snapshot, !confirming, session.mode == .live else { return }
        guard !session.privateInput, !session.skill.manifest.requestsContext, session.skill.panelScript == nil,
              session.skill.manifest.network?.isEmpty != false else {
            ActionList.notify("Widgets require a panel without private inputs, scripts or direct networking.")
            return
        }
        let inputs = session.arguments.merging(snapshot.inputs ?? [:]) { _, current in current }
        guard case .success(let arguments) = session.skill.manifest.validate(inputs) else {
            ActionList.notify("This widget’s inputs don’t match the skill.")
            return
        }
        confirming = true
        defer { confirming = false }
        let alert = NSAlert()
        alert.messageText = "Pin “\(snapshot.title)” to Home?"
        alert.informativeText = "Quickly saves the launch inputs for “\(session.skill.manifest.title)” and reloads its panel to refresh this widget when you open Home. Only approved reads can run."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Pin Widget")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn, !session.isFinished else { return }
        pin(session, snapshot: snapshot, arguments: arguments)
    }

    private func pin(_ session: PanelSession, snapshot: WidgetSnapshot, arguments: [String: SkillValue]) {
        let home = HomeStore.shared
        let current = pins.first { $0.skillID == session.skill.id && $0.arguments == arguments }
        let pin = Pin(id: current?.id ?? UUID(), skillID: session.skill.id, version: session.apiVersion,
                      title: snapshot.title, arguments: arguments)
        pins.removeAll { $0.id == pin.id }
        pins.append(pin)
        loading.removeValue(forKey: pin.id)?.tearDown()
        values[pin.id] = snapshot
        errors[pin.id] = nil
        updated[pin.id] = Date()
        if home.activeLayout.widgetIDs?.contains(pin.id) != true { home.activeLayout.toggleWidget(pin.id) }
        else if let index = home.activeLayout.sections.firstIndex(where: { $0.id == .widgets }) {
            home.activeLayout.enabled = true
            home.activeLayout.sections[index].enabled = true
        }
        home.onChange?()
        ActionList.notify("Widget pinned to Home")
    }

    func unpin(_ id: UUID, editing: Bool = false) {
        let home = HomeStore.shared
        if editing {
            if home.editorLayout.widgetIDs?.contains(id) == true { home.editorLayout.toggleWidget(id) }
        } else if home.activeLayout.widgetIDs?.contains(id) == true { home.activeLayout.toggleWidget(id) }
        if home.layout.widgetIDs?.contains(id) != true && !home.profiles.contains(where: { $0.layout.widgetIDs?.contains(id) == true }) {
            remove(id)
        }
    }

    private func remove(_ id: UUID) {
        pins.removeAll { $0.id == id }
        loading.removeValue(forKey: id)?.tearDown()
        values[id] = nil
        errors[id] = nil
        updated[id] = nil
    }

    func removeAll(for skillID: String) {
        let home = HomeStore.shared
        for pin in pins where pin.skillID == skillID {
            if home.layout.widgetIDs?.contains(pin.id) == true { home.layout.toggleWidget(pin.id) }
            for i in home.profiles.indices where home.profiles[i].layout.widgetIDs?.contains(pin.id) == true {
                home.profiles[i].layout.toggleWidget(pin.id)
            }
            remove(pin.id)
        }
    }

    func invalidate() {
        for session in loading.values { session.tearDown() }
        loading.removeAll()
        values.removeAll()
        errors.removeAll()
        updated.removeAll()
        HomeStore.shared.onChange?()
    }

    func open(_ id: UUID) {
        guard let pin = pins.first(where: { $0.id == id }),
              let skill = SkillCenter.shared.skills.first(where: { $0.id == pin.skillID }) else {
            ActionList.notify("Skill unavailable")
            return
        }
        if !SkillCenter.shared.runIfTrusted(skill, arguments: pin.arguments, confidence: 1, direct: true) {
            ReviewWindowController.shared.show(skill: skill, arguments: pin.arguments)
        }
    }

    func row(for id: UUID) -> LauncherRow? {
        guard let pin = pins.first(where: { $0.id == id }) else { return nil }
        let snapshot = values[id]
        let detail = errors[id] ?? [snapshot?.value, snapshot?.detail].compactMap { $0 }.joined(separator: " · ")
        return LauncherRow(icon: .symbol("chart.xyaxis.line"), title: snapshot?.title ?? pin.title,
                           detail: detail.isEmpty ? "Refreshing…" : detail, action: .widget(id), snapshot: snapshot)
    }

    func refresh(_ id: UUID, force: Bool = false) {
        guard loading[id] == nil, let pin = pins.first(where: { $0.id == id }),
              force || Date().timeIntervalSince(updated[id] ?? .distantPast) > 300 else { return }
        updated[id] = Date()
        guard let skill = SkillCenter.shared.store.skill(id: pin.skillID),
              skill.manifest.isPanel, !skill.manifest.requestsContext, skill.panelScript == nil,
              skill.manifest.network?.isEmpty != false, SkillCenter.fingerprint(of: skill) == pin.version,
              case .success(let args) = skill.manifest.validate(pin.arguments) else {
            errors[id] = "Skill changed. Open and pin again."
            values[id] = nil
            HomeStore.shared.onChange?()
            return
        }
        let session = PanelSession(skill: skill, arguments: args, mode: .widget)
        loading[id] = session
        let host = NSWindow(contentRect: NSRect(origin: .zero, size: PanelSession.size(for: skill.manifest)),
                            styleMask: .borderless, backing: .buffered, defer: true)
        host.isReleasedWhenClosed = false
        host.contentView = session.webView
        func finish(_ value: WidgetSnapshot?, _ error: String?) {
            guard loading[id] === session else { return }
            loading[id] = nil
            session.onSnapshot = nil
            session.onError = nil
            session.tearDown()
            host.contentView = nil
            updated[id] = Date()
            values[id] = value
            errors[id] = error
            HomeStore.shared.onChange?()
        }
        session.onSnapshot = { value in Task { @MainActor in finish(value, nil) } }
        session.onError = { message in Task { @MainActor in finish(nil, message) } }
        session.load()
        Task {
            try? await Task.sleep(for: .seconds(30))
            finish(nil, session.requestError ?? "No update. Open to retry.")
        }
    }
}

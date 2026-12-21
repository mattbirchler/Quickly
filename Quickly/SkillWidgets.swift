import AppKit
import Observation
import QuicklyKit

struct WidgetReview {
    let original: WidgetPin?
    let layoutID: UUID?
    var action: String { original == nil ? "Open to Pin" : "Open to Update" }
}

/// A pin stores the approved skill version and its checked inputs. Returned
/// account data stays in memory. A changed skill cannot run out of sight.
@Observable final class SkillWidgets {
    typealias Pin = WidgetPin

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
        guard !session.privateInput, session.skill.supportsWidget else {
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
        let original = session.widgetReview?.original
        if let original {
            alert.messageText = "Update “\(original.title)” on Home?"
            alert.informativeText = "Replace this widget with “\(snapshot.title)” (\(snapshot.value)). Its position stays the same in every layout that uses it. Only approved reads can refresh it."
        } else {
            alert.messageText = "Pin “\(snapshot.title)” to Home?"
            alert.informativeText = "Quickly saves the launch inputs for “\(session.skill.manifest.title)” and reloads its panel to refresh this widget when you open Home. Only approved reads can run."
        }
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: original == nil ? "Pin Widget" : "Update Widget")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn, !session.isFinished else { return }
        guard snapshot == session.snapshot, let current = SkillCenter.shared.store.skill(id: session.skill.id),
              current == session.skill, SkillCenter.fingerprint(of: current) == session.apiVersion else {
            ActionList.notify("The panel changed. Open it again to review the latest view.")
            return
        }
        let home = HomeStore.shared
        let layoutID = session.widgetReview.map { $0.layoutID } ?? home.activeID
        if original == nil, let layoutID, !home.profiles.contains(where: { $0.id == layoutID }) {
            ActionList.notify("This layout was removed. Choose another layout in Home settings.")
            return
        }
        let pin: Pin
        do {
            let update = try Pin.updating(pins, replacing: original, skillID: current.id, version: session.apiVersion,
                                          title: snapshot.title, arguments: arguments)
            pin = update.pin
            pins = update.pins
        } catch {
            ActionList.notify(error.localizedDescription)
            return
        }
        session.widgetReview = nil
        loading.removeValue(forKey: pin.id)?.tearDown()
        values[pin.id] = snapshot
        errors[pin.id] = nil
        updated[pin.id] = Date()
        // Editing from Settings may target an inactive layout.
        if original != nil {
            home.onChange?()
            ActionList.notify("Widget updated")
            return
        }
        home.pinWidget(pin.id, in: layoutID)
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

    func add(_ skill: Skill, layoutID: UUID?) {
        guard skill.supportsWidget else { return }
        ReviewWindowController.shared.showWidget(WidgetReview(original: nil, layoutID: layoutID), skill: skill)
    }

    func open(_ id: UUID, editing: Bool = false) {
        guard let pin = pins.first(where: { $0.id == id }),
              let skill = SkillCenter.shared.store.skill(id: pin.skillID) else {
            ActionList.notify("Widget skill unavailable. Restore it in Skills or unpin this widget.")
            return
        }
        guard skill.supportsWidget else {
            ActionList.notify("This skill no longer supports widgets. Review it in Skills.")
            SkillsBrowserController.shared.show(selecting: pin.skillID)
            return
        }
        let changed = SkillCenter.fingerprint(of: skill) != pin.version
        if editing || changed || (try? skill.manifest.validate(pin.arguments).get()) == nil {
            ReviewWindowController.shared.showWidget(WidgetReview(original: pin, layoutID: nil), skill: skill, changed: changed)
        } else if !SkillCenter.shared.runIfTrusted(skill, arguments: pin.arguments, confidence: 1, direct: true) {
            ReviewWindowController.shared.show(skill: skill, arguments: pin.arguments)
        }
    }

    /// Prompt only after the reviewed panel publishes a real summary. If
    /// cancelled, the panel's Pin action can retry with different inputs.
    func reviewUpdate(_ review: WidgetReview, in session: PanelSession) {
        session.widgetReview = review
        session.onSnapshot = { [weak session] _ in
            guard let session else { return }
            session.onSnapshot = nil
            Task { @MainActor in
                guard !session.isFinished, session.widgetReview != nil else { return }
                self.confirmPin(session)
            }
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
        func unavailable(_ reason: String) {
            errors[id] = reason
            values[id] = nil
            HomeStore.shared.onChange?()
        }
        guard let skill = SkillCenter.shared.store.skill(id: pin.skillID) else {
            return unavailable("Skill unavailable · Check Skills")
        }
        guard skill.supportsWidget else { return unavailable("Widget unsupported · Open Skills") }
        guard SkillCenter.fingerprint(of: skill) == pin.version else {
            return unavailable("Skill changed · Click to review")
        }
        guard case .success(let args) = skill.manifest.validate(pin.arguments) else {
            return unavailable("Inputs changed · Click to edit")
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

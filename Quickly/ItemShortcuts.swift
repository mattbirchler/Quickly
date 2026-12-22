import AppKit
import Carbon.HIToolbox
import Observation
import QuicklyKit

/// Shortcuts belong to this Mac. A skill file cannot install a shortcut,
/// and recording one never changes trust.
@Observable
final class ItemShortcuts {
    static let shared = ItemShortcuts()

    // Keep existing skill bindings. AppCatalog IDs start with "app:",
    // a prefix that is not valid in skill identifiers.
    private let file = AppDelegate.supportFolder.appendingPathComponent("skill-shortcuts.json")
    private(set) var assignments: [String: KeyCombo]
    private(set) var unavailable: Set<String> = []
    private var launcher: HotkeyCenter?
    private var emoji: HotkeyCenter?
    private var clipboard: HotkeyCenter?
    enum Target {
        case skill(Skill)
        case app(SearchItem)
        case mac(MacCommand)
        var title: String {
            switch self {
            case .skill(let skill): skill.manifest.title
            case .app(let app): app.title
            case .mac(let command): command.title
            }
        }
    }
    private var invoke: ((Target) -> Void)?
    private var skills: [String: Target] = [:]
    private var apps: [String: Target] = [:]
    private let commands = Dictionary(uniqueKeysWithValues: MacCommand.fixed.compactMap { command in command.id.map { ($0, Target.mac(command)) } })
    private func target(_ id: String) -> Target? { skills[id] ?? apps[id] ?? commands[id] }
    private var registrations: [String: Hotkey] = [:]
    private var held: Set<String> = []
    private(set) var recording = false

    private init() {
        assignments = (try? JSONDecoder().decode([String: KeyCombo].self, from: Data(contentsOf: file))) ?? [:]
    }

    func connect(launcher: HotkeyCenter, emoji: HotkeyCenter, clipboard: HotkeyCenter, invoke: @escaping (Target) -> Void) {
        self.launcher = launcher
        self.emoji = emoji
        self.clipboard = clipboard
        self.invoke = invoke
        restore()
    }

    /// Keep registrations across edits, but always invoke the current version.
    func sync(_ skills: [Skill]) {
        self.skills = Dictionary(skills.map { ($0.id, Target.skill($0)) }, uniquingKeysWith: { first, _ in first })
        reconcile()
    }

    func syncApps(_ items: [SearchItem]) {
        let installed = items.filter { $0.kind == .app && $0.bundleID != Bundle.main.bundleIdentifier }
        apps = Dictionary(installed.map { ($0.id, Target.app($0)) }, uniquingKeysWith: { first, _ in first })
        reconcile()
    }

    private func reconcile() {
        registrations = registrations.filter { target($0.key) != nil }
        held.formIntersection(registrations.keys)
        restore()
    }

    // Release every Quickly shortcut so the recorder can detect a conflict
    // without accidentally performing the action bound to that combination.
    func suspend() {
        recording = true
        registrations.removeAll()
        held.removeAll()
        launcher?.suspend()
        emoji?.suspend()
        clipboard?.suspend()
        ToastCenter.shared.recordingShortcut = true
    }

    func resume() {
        recording = false
        launcher?.resume()
        emoji?.resume()
        clipboard?.resume()
        ToastCenter.shared.recordingShortcut = false
        restore()
    }

    func conflict(_ combo: KeyCombo, except id: String? = nil) -> String? {
        for (key, saved) in assignments where key != id && saved == combo {
            if let owner = target(key) {
                return "\(combo.display) is assigned to “\(owner.title)”."
            }
        }
        if combo == KeyCombo(keyCode: UInt16(kVK_ANSI_K), flags: .command) { return "⌘K opens Actions in Quickly." }
        if combo == KeyCombo(keyCode: UInt16(kVK_ANSI_D), flags: .command) { return "⌘D starts dictation in Quickly." }
        if combo.modifiers == UInt32(cmdKey), [kVK_Return, kVK_Escape].contains(Int(combo.keyCode)) {
            return "\(combo.display) is reserved for Quickly notifications."
        }
        return nil
    }

    /// Try registering before replacing the saved binding. A failed edit
    /// leaves the previous shortcut available when recording finishes.
    func assign(_ combo: KeyCombo, to id: String) -> String? {
        guard target(id) != nil else { return "This item is no longer available." }
        if combo == launcher?.combo { return "\(combo.display) already opens Quickly." }
        if combo == emoji?.combo { return "\(combo.display) already opens the emoji picker." }
        if clipboard?.isOn == true, combo == clipboard?.combo { return "\(combo.display) already opens your clipboard history." }
        if let problem = conflict(combo, except: id) { return problem }
        guard let key = register(combo, for: id) else { return "\(combo.display) is in use by another app." }
        guard save(combo, for: id) else { return "Couldn’t save the shortcut." }
        registrations[id] = key
        unavailable.remove(id)
        return nil
    }

    @discardableResult
    func clear(_ id: String) -> Bool {
        guard assignments[id] != nil else { return true }
        guard save(nil, for: id) else { return false }
        registrations[id] = nil
        held.remove(id)
        unavailable.remove(id)
        return true
    }

    private func save(_ combo: KeyCombo?, for id: String) -> Bool {
        var updated = assignments
        // If an app was removed and its key was deliberately reassigned,
        // reinstalling the app must not break the new owner's shortcut.
        if let combo { updated = updated.filter { $0.value != combo || $0.key == id } }
        updated[id] = combo
        do { try JSONEncoder().encode(updated).write(to: file, options: .atomic) }
        catch { return false }
        assignments = updated
        return true
    }

    private func restore() {
        guard !recording, invoke != nil else { return }
        var failed = Set<String>()
        for (id, combo) in assignments {
            guard target(id) != nil, registrations[id] == nil else { continue }
            if combo != launcher?.combo, combo != emoji?.combo, clipboard?.isOn != true || combo != clipboard?.combo, conflict(combo, except: id) == nil,
               let key = register(combo, for: id) {
                registrations[id] = key
            } else {
                failed.insert(id)
            }
        }
        unavailable = failed
    }

    private func register(_ combo: KeyCombo, for id: String) -> Hotkey? {
        guard combo.modifiers & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        return Hotkey(combo, onRelease: { [weak self] _ in self?.held.remove(id) }) { [weak self] _ in
            guard let self, !recording, held.insert(id).inserted,
                  let current = target(id) else { return }
            invoke?(current)
        }
    }
}

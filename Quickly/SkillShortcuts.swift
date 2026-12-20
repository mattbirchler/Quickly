import AppKit
import Carbon.HIToolbox
import Observation
import QuicklyKit

/// Shortcuts belong to this Mac. A skill file cannot install a shortcut,
/// and recording one never changes trust.
@Observable
final class SkillShortcuts {
    static let shared = SkillShortcuts()

    private let file = AppDelegate.supportFolder.appendingPathComponent("skill-shortcuts.json")
    private(set) var assignments: [String: KeyCombo]
    private(set) var unavailable: Set<String> = []
    private var launcher: HotkeyCenter?
    private var emoji: HotkeyCenter?
    private var invoke: ((Skill) -> Void)?
    private var skills: [Skill] = []
    private var registrations: [String: Hotkey] = [:]
    private var held: Set<String> = []
    private var recording = false

    private init() {
        assignments = (try? JSONDecoder().decode([String: KeyCombo].self, from: Data(contentsOf: file))) ?? [:]
    }

    func connect(launcher: HotkeyCenter, emoji: HotkeyCenter, invoke: @escaping (Skill) -> Void) {
        self.launcher = launcher
        self.emoji = emoji
        self.invoke = invoke
        restore()
    }

    /// Keep registrations across edits, but always invoke the current version.
    func sync(_ skills: [Skill]) {
        self.skills = skills
        let ids = Set(skills.map(\.id))
        registrations = registrations.filter { ids.contains($0.key) }
        held.formIntersection(ids)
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
        ToastCenter.shared.recordingShortcut = true
    }

    func resume() {
        recording = false
        launcher?.resume()
        emoji?.resume()
        ToastCenter.shared.recordingShortcut = false
        restore()
    }

    func conflict(_ combo: KeyCombo, except id: String? = nil) -> String? {
        if let skill = skills.first(where: { $0.id != id && assignments[$0.id] == combo }) {
            return "\(combo.display) already runs “\(skill.manifest.title)”."
        }
        if combo == KeyCombo(keyCode: UInt16(kVK_ANSI_D), flags: .command) { return "⌘D starts dictation in Quickly." }
        if combo.modifiers == UInt32(cmdKey), [kVK_Return, kVK_Escape].contains(Int(combo.keyCode)) {
            return "\(combo.display) is reserved for Quickly notifications."
        }
        return nil
    }

    /// Try registering before replacing the saved binding. A failed edit
    /// leaves the previous shortcut available when recording finishes.
    func assign(_ combo: KeyCombo, to id: String) -> String? {
        guard skills.contains(where: { $0.id == id }) else { return "This skill is no longer available." }
        if combo == launcher?.combo { return "\(combo.display) already opens Quickly." }
        if combo == emoji?.combo { return "\(combo.display) already opens the emoji picker." }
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
        updated[id] = combo
        do { try JSONEncoder().encode(updated).write(to: file, options: .atomic) }
        catch { return false }
        assignments = updated
        return true
    }

    private func restore() {
        guard !recording, invoke != nil else { return }
        var failed = Set<String>()
        for skill in skills {
            let id = skill.id
            guard let combo = assignments[id], registrations[id] == nil else { continue }
            if combo != launcher?.combo, combo != emoji?.combo, conflict(combo, except: id) == nil,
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
                  let skill = skills.first(where: { $0.id == id }) else { return }
            invoke?(skill)
        }
    }
}

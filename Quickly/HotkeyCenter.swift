import AppKit

/// Owns the launcher's shortcut: remembers it, registers it, and lets
/// Settings change it.
final class HotkeyCenter {
    private static let key = "launcherHotkey"
    private var hotkey: Hotkey?
    private let handler: Hotkey.Handler

    private(set) var combo: KeyCombo
    /// False when another app holds the shortcut.
    private(set) var isRegistered = false

    init(handler: @escaping Hotkey.Handler) {
        self.handler = handler
        if let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode(KeyCombo.self, from: data) {
            combo = saved
        } else {
            combo = .optionSpace
        }
        register()
    }

    /// Returns false, and keeps the old shortcut, when the new one is taken.
    @discardableResult
    func change(to new: KeyCombo) -> Bool {
        let old = combo
        hotkey = nil
        combo = new
        register()
        guard isRegistered else {
            combo = old
            register()
            return false
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: Self.key)
        return true
    }

    /// While Settings is recording a new shortcut, the current one shouldn't fire.
    func suspend() {
        hotkey = nil
        isRegistered = false
    }

    func resume() {
        if hotkey == nil { register() }
    }

    private func register() {
        hotkey = Hotkey(combo, handler: handler)
        isRegistered = hotkey != nil
    }
}

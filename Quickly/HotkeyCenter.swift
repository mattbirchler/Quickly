import AppKit

/// Owns one system-wide shortcut: remembers it, registers it, and lets
/// Settings change it.
final class HotkeyCenter {
    private let key: String
    private var hotkey: Hotkey?
    private let onRelease: Hotkey.Handler?
    private let handler: Hotkey.Handler

    private(set) var combo: KeyCombo
    /// False when another app holds the shortcut.
    private(set) var isRegistered = false

    /// - Parameter key: where the shortcut is kept in the app's defaults.
    init(key: String, default fallback: KeyCombo, onRelease: Hotkey.Handler? = nil, handler: @escaping Hotkey.Handler) {
        self.key = key
        self.handler = handler
        self.onRelease = onRelease
        if let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(KeyCombo.self, from: data) {
            combo = saved
        } else {
            combo = fallback
        }
        register()
    }

    /// Off while the feature it opens is off, so other apps can use the keys.
    var isOn = true {
        didSet {
            guard isOn != oldValue else { return }
            hotkey = nil
            register()
        }
    }

    /// Returns false, and keeps the old shortcut, when the new one is taken.
    @discardableResult
    func change(to new: KeyCombo) -> Bool {
        let old = combo
        hotkey = nil
        combo = new
        register()
        guard isRegistered || !isOn else {
            combo = old
            register()
            return false
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: key)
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
        hotkey = !isOn ? nil : Hotkey(combo, onRelease: onRelease, handler: handler)
        isRegistered = hotkey != nil
    }
}

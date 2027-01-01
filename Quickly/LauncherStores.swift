import AppKit
import Observation
import QuicklyKit

/// Aliases, fallbacks and misses: small lists the launcher reads on every
/// keystroke, so each is held in memory and written only when it changes.
@Observable
final class AliasStore {
    static let shared = AliasStore()
    private let file = AppDelegate.supportFolder.appendingPathComponent("aliases.json")
    private(set) var aliases: Aliases

    private init() {
        aliases = (try? JSONDecoder().decode(Aliases.self, from: Data(contentsOf: file))) ?? Aliases()
    }

    /// Returns what's wrong with the alias, or nil when it was saved.
    @discardableResult
    func set(_ alias: String, for target: String) -> String? {
        var copy = aliases
        if let problem = copy.set(alias, for: target) { return problem }
        aliases = copy
        try? JSONEncoder().encode(aliases).write(to: file, options: .atomic)
        return nil
    }

    func remove(_ target: String) {
        guard aliases.alias(for: target) != nil else { return }
        set("", for: target)
    }
}

@Observable
final class FallbackStore {
    static let shared = FallbackStore()
    private static let key = "fallbacks"
    var list: [Fallback] { didSet { save() } }

    private init() {
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Fallback].self, from: $0) }
        list = saved ?? Fallback.defaults
    }

    /// Called when the list changes, so saved links can be found by name.
    var onChange: (() -> Void)?

    /// The searches that can be shown: switched on and well formed.
    var active: [Fallback] { list.filter { $0.enabled && $0.problem == nil && !$0.isQuicklink } }

    /// Saved links, as things the launcher can find.
    var quicklinks: [SearchItem] { list.compactMap(\.searchItem) }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: Self.key)
        onChange?()
    }

    func reset() { list = Fallback.defaults }
}

@Observable
final class MissStore {
    static let shared = MissStore()
    static let key = "recordMisses"
    private let file = AppDelegate.supportFolder.appendingPathComponent("misses.json")
    private(set) var log: MissLog

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.key)
            if !newValue { clear() }
        }
    }

    private init() {
        log = (try? JSONDecoder.withDates.decode(MissLog.self, from: Data(contentsOf: file))) ?? MissLog()
    }

    func record(_ text: String) {
        // The benchmark types nonsense on purpose.
        guard enabled, !DebugCommands.isInstalled || CommandLine.arguments.contains("--record-misses") else { return }
        log.record(text)
        save()
    }

    func remove(_ id: String) {
        log.remove(id)
        save()
    }

    func clear() {
        log.clear()
        save()
    }

    private func save() {
        try? JSONEncoder.withDates.encode(log).write(to: file, options: .atomic)
    }
}

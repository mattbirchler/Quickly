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

/// Saved text. Kept in a file of its own, not in the preferences, since it can be long and personal.
@Observable
final class SnippetStore {
    static let shared = SnippetStore()
    private let file = AppDelegate.supportFolder.appendingPathComponent("snippets.json")
    var list: [Snippet] { didSet { save() } }
    var onChange: (() -> Void)?

    private init() {
        list = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Snippet].self, from: $0) } ?? []
    }

    var searchItems: [SearchItem] { list.compactMap(\.searchItem) }

    func snippet(for itemID: String) -> Snippet? {
        guard itemID.hasPrefix(Snippet.idPrefix) else { return nil }
        let id = itemID.dropFirst(Snippet.idPrefix.count)
        return list.first { $0.id.uuidString == id }
    }

    /// - Returns: the new snippet's id, for Settings to open it.
    @discardableResult
    func add(name: String, text: String) -> UUID {
        let new = Snippet(name: name, text: text)
        list.append(new)
        return new.id
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        onChange?()
    }
}

/// Answers copied from the launcher. Follows the launcher history switch: off means nothing is kept.
@Observable
final class CalculationStore {
    static let shared = CalculationStore()
    private let file = AppDelegate.supportFolder.appendingPathComponent("calculations.json")
    private(set) var history: CalculationHistory

    private init() {
        history = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(CalculationHistory.self, from: $0) } ?? CalculationHistory()
    }

    func record(question: String, display: String, copyable: String) {
        guard LauncherHistory.shared.enabled else { return }
        let before = history
        history.record(question: question, display: display, copyable: copyable)
        if history != before { save() }
    }

    func clear() {
        history.clear()
        try? FileManager.default.removeItem(at: file)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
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

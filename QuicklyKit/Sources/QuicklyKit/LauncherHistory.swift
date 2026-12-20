import Foundation
import Observation

/// Submitted launcher text, newest first. The draft and cursor live only
/// for the current trip through history and never go into preferences.
@MainActor @Observable
public final class LauncherHistory {
    public static let shared = LauncherHistory()
    public static let limit = 50
    private static let entriesKey = "launcherQueryHistory"
    private static let disabledKey = "disableLauncherQueryHistory"
    private let defaults: UserDefaults
    public private(set) var entries: [String]
    public var enabled: Bool {
        didSet {
            defaults.set(!enabled, forKey: Self.disabledKey)
            if !enabled { clear() }
        }
    }

    public struct Input: Equatable {
        public let text: String
        public let selection: NSRange

        public init(_ text: String, selection: NSRange? = nil) {
            self.text = text
            self.selection = selection ?? NSRange(location: text.utf16.count, length: 0)
        }
    }

    private var draft: Input?
    /// One-based position in history, or zero when editing normally.
    public private(set) var position = 0

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let disabled = defaults.bool(forKey: Self.disabledKey)
        enabled = !disabled
        entries = disabled ? [] : Array((defaults.stringArray(forKey: Self.entriesKey) ?? []).prefix(Self.limit))
    }

    public func submit(_ text: String) {
        reset()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !query.isEmpty, entries.first != query else { return }
        entries = [query] + entries.lazy.filter { $0 != query }.prefix(Self.limit - 1)
        defaults.set(entries, forKey: Self.entriesKey)
    }

    public func older(from current: Input) -> Input? {
        guard !entries.isEmpty else { return nil }
        if position == 0 { draft = current }
        position = min(position + 1, entries.count)
        return Input(entries[position - 1])
    }

    public func newer() -> Input? {
        guard position > 0 else { return nil }
        position -= 1
        if position > 0 { return Input(entries[position - 1]) }
        defer { draft = nil }
        return draft
    }

    public func reset() {
        position = 0
        draft = nil
    }

    public func clear() {
        reset()
        entries = []
        defaults.removeObject(forKey: Self.entriesKey)
    }
}

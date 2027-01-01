import Foundation

/// Answers that were copied from the launcher, newest first: what was typed
/// and what it came to. Kept on this Mac, so an answer can be had again.
public struct CalculationHistory: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        /// What was typed: "5 km in mi".
        public var question: String
        /// The answer as the launcher showed it: "5 km = 3.107 mi".
        public var display: String
        /// What Return copied: "3.107".
        public var copyable: String
        public var date: Date
        public var id: String { question.lowercased() }
    }

    public static let limit = 50
    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public mutating func record(question: String, display: String, copyable: String, at date: Date = Date()) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, question.count <= 200, !copyable.isEmpty, Self.wanted(question) == nil else { return }
        let entry = Entry(question: question, display: String(display.prefix(200)), copyable: String(copyable.prefix(200)), date: date)
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(Self.limit))
    }

    public mutating func clear() { entries = [] }

    private static let names = ["calculation history", "calculator history", "calc history", "calculations", "recent calculations", "math history"]

    /// The words after the list's name when the list is being asked for: "calc history tip" gives "tip".
    public static func wanted(_ text: String) -> String? {
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let lower = text.lowercased()
        for name in names where lower == name || lower.hasPrefix(name + " ") {
            return String(text.dropFirst(name.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// True when enough of the list's name is typed to offer it: "calcu", "calc his".
    public static func isOffered(for text: String) -> Bool {
        let lower = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return lower.count >= 4 && wanted(lower) == nil && names.prefix(3).contains { $0.hasPrefix(lower) }
    }

    public func search(_ text: String, limit: Int) -> [Entry] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let found = words.isEmpty ? entries : entries.filter { entry in
            words.allSatisfy { entry.question.localizedStandardContains($0) || entry.display.localizedStandardContains($0) }
        }
        return Array(found.prefix(limit))
    }
}

/// Quickly's settings in one file, for moving to another Mac. It carries what
/// was set up by hand: snippets, quicklinks and web searches, aliases,
/// shortcuts, themes, Home and the switches in Settings. It leaves out what
/// was gathered along the way (history, usage, clipboard), anything secret
/// (connections) and which skills are trusted, which is decided on each Mac.
public struct SettingsArchive: Codable, Equatable, Sendable {
    public static let format = 1
    public static let fileExtension = "quicklysettings"
    public static let largest = 4_000_000

    /// Preferences that travel. A value is kept as a property list.
    public static let defaultsKeys: Set<String> = [
        "fallbacks", "quicklyThemes.v1", "quicklyAppearance", "launcherHome", "homeProfiles", "homeHidden",
        "launcherHotkey", "emojiHotkey", "clipboardHotkey", "emojiTone", "emojiTones",
        "clipboardHistory", "clipboardLifetime", "clipboardExcludedApps", "terminalApp", "editSelectedText",
        "recordUsage", "recordMisses", "disableLauncherQueryHistory", "skillEditor", "buildModel", "buildBudget", "routerFallback",
    ]
    /// Files in Quickly's support folder that travel. Each is JSON.
    public static let fileNames: Set<String> = ["snippets.json", "aliases.json", "skill-shortcuts.json"]

    public var format: Int
    public var made: Date
    public var defaults: [String: Data]
    public var files: [String: Data]

    public enum Problem: Error, Equatable {
        case notSettings, newer, tooLarge

        public var message: String {
            switch self {
            case .notSettings: "That isn’t a Quickly settings file."
            case .newer: "That file is from a newer Quickly. Update this one first."
            case .tooLarge: "That file is too large to be Quickly’s settings."
            }
        }
    }

    /// Gathers the settings as they are now.
    public init(defaults: UserDefaults, folder: URL, at date: Date = Date()) {
        format = Self.format
        made = date
        self.defaults = [:]
        files = [:]
        for key in Self.defaultsKeys.sorted() {
            guard let value = defaults.object(forKey: key), PropertyListSerialization.propertyList([value], isValidFor: .binary),
                  let data = try? PropertyListSerialization.data(fromPropertyList: [value], format: .binary, options: 0) else { continue }
            self.defaults[key] = data
        }
        for name in Self.fileNames.sorted() {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(name)), Self.isJSON(data) { files[name] = data }
        }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Reads a settings file, keeping only what this Quickly knows how to use.
    public init(data: Data) throws(Problem) {
        guard data.count <= Self.largest else { throw .tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var read = try? decoder.decode(Self.self, from: data), read.format >= 1 else { throw .notSettings }
        guard read.format <= Self.format else { throw .newer }
        read.defaults = read.defaults.filter { Self.defaultsKeys.contains($0.key) && Self.value(in: $0.value) != nil }
        read.files = read.files.filter { Self.fileNames.contains($0.key) && Self.isJSON($0.value) }
        self = read
    }

    private static func isJSON(_ data: Data) -> Bool {
        data.count <= 1_000_000 && (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil
    }

    private static func value(in data: Data) -> Any? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any])?.first
    }

    public var isEmpty: Bool { defaults.isEmpty && files.isEmpty }

    /// How many snippets, and how many saved searches and quicklinks, for the question before importing.
    public var counts: (snippets: Int, links: Int, aliases: Int) {
        let snippets = files["snippets.json"].flatMap { try? JSONDecoder().decode([Snippet].self, from: $0) }?.count ?? 0
        let links = defaults["fallbacks"].flatMap { Self.value(in: $0) as? Data }.flatMap { try? JSONDecoder().decode([Fallback].self, from: $0) }?.count ?? 0
        let aliases = files["aliases.json"].flatMap { try? JSONDecoder().decode(Aliases.self, from: $0) }?.byTarget.count ?? 0
        return (snippets, links, aliases)
    }

    /// Replaces the settings this file carries. Ones it doesn't carry are left alone.
    /// The app has to start again afterwards: it read the old ones when it opened.
    public func apply(to defaults: UserDefaults, folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in files where Self.fileNames.contains(name) {
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        }
        for (key, data) in self.defaults where Self.defaultsKeys.contains(key) {
            if let value = Self.value(in: data) { defaults.set(value, forKey: key) }
        }
    }
}

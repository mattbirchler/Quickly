import Foundation

public struct HomeProfile: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var layout: LauncherHome
    public var application: String?
    /// UUID of a connected display, or "external" for any external display.
    public var display: String?
    public var hours: Hours?
    public var enabled = true

    public struct Hours: Codable, Equatable, Sendable {
        public var start: Int
        public var end: Int
        public init(start: Int = 540, end: Int = 1020) { self.start = start; self.end = end }

        public func contains(_ minute: Int) -> Bool {
            if start == end { return true }
            return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
        }
    }

    public init(name: String, layout: LauncherHome) {
        self.id = UUID()
        self.name = name
        self.layout = layout
    }

    public static func resolve(_ profiles: [HomeProfile], focus: UUID?, app: String?, displays: Set<String>, minute: Int) -> UUID? {
        if let focus, profiles.contains(where: { $0.id == focus && $0.enabled }) { return focus }
        return profiles.first { profile in
            guard profile.enabled, profile.application != nil || profile.hours != nil || profile.display != nil else { return false }
            if let application = profile.application, application != app { return false }
            if let display = profile.display, !displays.contains(display) { return false }
            return profile.hours?.contains(minute) ?? true
        }?.id
    }
}

public struct HomeDocument: Equatable, Sendable {
    public let path: String
    public let modified: Date

    public static func recent(in folder: URL, extensions: String, days: Int, now: Date = Date()) throws -> [Self] {
        let allowed = Set(extensions.lowercased().split { ", .;".contains($0) }.map(String.init))
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        var files: [Self] = []
        for url in urls {
            try Task.checkCancellation()
            guard allowed.isEmpty || allowed.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let date = values.contentModificationDate,
                  days == 0 || now.timeIntervalSince(date) <= Double(days) * 86400 else { continue }
            files.append(.init(path: url.path, modified: date))
        }
        return files.sorted { $0.modified == $1.modified ? $0.path < $1.path : $0.modified > $1.modified }
    }
}

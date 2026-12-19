import Foundation

/// A skill read from its folder: the manifest and the script it runs.
public struct Skill: Equatable, Sendable {
    public var manifest: SkillManifest
    public var script: String
    public var readme: String?
    public var folder: URL

    public init(manifest: SkillManifest, script: String, readme: String? = nil, folder: URL) {
        self.manifest = manifest
        self.script = script
        self.readme = readme
        self.folder = folder
    }

    public var id: String { manifest.id }
    public var entryURL: URL { folder.appendingPathComponent(manifest.entry) }
}

public struct SkillLoadError: Error, Equatable, Sendable, LocalizedError {
    public var errorDescription: String? { message }

    public let folder: URL
    public let message: String

    public init(folder: URL, message: String) {
        self.folder = folder
        self.message = message
    }
}

/// The skills folder: one `<id>.quicklyskill` folder per skill, each with a
/// `skill.json`, a script, and optionally a README and older versions.
public struct SkillStore: Sendable {
    public static let folderExtension = "quicklyskill"
    public static let manifestName = "skill.json"
    /// Scripts are a page or two. Anything far bigger isn't one.
    static let maxScriptBytes = 256 * 1024

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func folder(for id: String) -> URL {
        root.appendingPathComponent(id + "." + Self.folderExtension, isDirectory: true)
    }

    /// Every skill in the folder, and the ones that can't be read with why.
    public func load() -> (skills: [Skill], broken: [SkillLoadError]) {
        let folders = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == Self.folderExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var skills: [Skill] = []
        var broken: [SkillLoadError] = []
        for folder in folders {
            switch Self.read(folder) {
            case .success(let skill): skills.append(skill)
            case .failure(let error): broken.append(error)
            }
        }
        return (skills, broken)
    }

    public func skill(id: String) -> Skill? {
        try? Self.read(folder(for: id)).get()
    }

    /// Reads and checks one skill folder. The folder may have been written
    /// by Claude or come from someone else, so nothing in it is trusted: the
    /// script has to be a plain file inside the folder, not a link out of it.
    public static func read(_ folder: URL) -> Result<Skill, SkillLoadError> {
        func fail(_ message: String) -> Result<Skill, SkillLoadError> {
            .failure(SkillLoadError(folder: folder, message: message))
        }
        let manifestURL = folder.appendingPathComponent(manifestName)
        guard let data = try? Data(contentsOf: manifestURL) else { return fail("There's no skill.json.") }
        let manifest: SkillManifest
        do {
            manifest = try JSONDecoder().decode(SkillManifest.self, from: data)
        } catch {
            return fail("skill.json can't be read: " + describe(error))
        }
        let problems = manifest.problems()
        guard problems.isEmpty else { return fail(problems.joined(separator: " ")) }

        let entry = folder.appendingPathComponent(manifest.entry)
        let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard let values, values.isSymbolicLink != true, values.isRegularFile == true else {
            return fail("The script \(manifest.entry) isn't a file in the skill's folder.")
        }
        guard (values.fileSize ?? 0) <= maxScriptBytes else { return fail("The script is too big to be a skill.") }
        guard let script = try? String(contentsOf: entry, encoding: .utf8) else { return fail("The script isn't text.") }
        let readme = try? String(contentsOf: folder.appendingPathComponent("README.md"), encoding: .utf8)
        return .success(Skill(manifest: manifest, script: script, readme: readme, folder: folder))
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): "“\(key.stringValue)” is missing."
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            "“\(context.codingPath.map(\.stringValue).joined(separator: "."))” has the wrong kind of value."
        case DecodingError.dataCorrupted(let context):
            context.codingPath.isEmpty ? "It isn't valid JSON." : "“\(context.codingPath.map(\.stringValue).joined(separator: "."))” has a value Quickly doesn't know."
        default: error.localizedDescription
        }
    }

    /// Saves a skill into the library, from wherever it was drafted. An
    /// existing skill with the same id becomes the previous version: its
    /// files move to `versions/<n>/` and the new one gets the next number.
    @discardableResult
    public func save(_ draft: Skill) throws -> Skill {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = folder(for: draft.id)
        var manifest = draft.manifest

        if let existing = try? Self.read(destination).get() {
            let archive = destination.appendingPathComponent("versions/\(existing.manifest.version)", isDirectory: true)
            try? files.removeItem(at: archive)
            try files.createDirectory(at: archive, withIntermediateDirectories: true)
            for name in [Self.manifestName, existing.manifest.entry, "README.md"] {
                let file = destination.appendingPathComponent(name)
                if files.fileExists(atPath: file.path) { try files.moveItem(at: file, to: archive.appendingPathComponent(name)) }
            }
            manifest.version = max(manifest.version, existing.manifest.version + 1)
        } else {
            try files.createDirectory(at: destination, withIntermediateDirectories: true)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest).write(to: destination.appendingPathComponent(Self.manifestName), options: .atomic)
        let entry = destination.appendingPathComponent(manifest.entry)
        try Data(draft.script.utf8).write(to: entry, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entry.path)
        if let readme = draft.readme {
            try Data(readme.utf8).write(to: destination.appendingPathComponent("README.md"), options: .atomic)
        }
        return Skill(manifest: manifest, script: draft.script, readme: draft.readme, folder: destination)
    }

    /// An id nothing in the library uses yet: "timer", then "timer-2", "timer-3".
    public func freeID(startingWith id: String) -> String {
        var candidate = id
        var number = 2
        while FileManager.default.fileExists(atPath: folder(for: candidate).path) {
            candidate = "\(id)-\(number)"
            number += 1
        }
        return candidate
    }

    /// Makes a copy of a skill under a new id.
    @discardableResult
    public func duplicate(id: String) throws -> Skill {
        guard var copy = skill(id: id) else { throw CocoaError(.fileNoSuchFile) }
        copy.manifest.id = freeID(startingWith: id + "-copy")
        copy.manifest.title += " copy"
        copy.manifest.version = 1
        copy.manifest.origin = .init(createdBy: "you", createdAt: ISO8601DateFormatter().string(from: Date()))
        return try save(copy)
    }

    /// Writes a skill as one file to share: a zip of its manifest, script
    /// and README. Run history, old versions and trust stay behind.
    public func export(id: String, to destination: URL) throws {
        guard let skill = skill(id: id) else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        let staging = files.temporaryDirectory.appendingPathComponent("quickly-export-" + UUID().uuidString)
        defer { try? files.removeItem(at: staging) }
        let folder = staging.appendingPathComponent(id + "." + Self.folderExtension, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in [Self.manifestName, skill.manifest.entry, "README.md"] {
            let source = skill.folder.appendingPathComponent(name)
            if files.fileExists(atPath: source.path) { try files.copyItem(at: source, to: folder.appendingPathComponent(name)) }
        }
        try? files.removeItem(at: destination)
        try Self.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", "--norsrc", folder.path, destination.path])
    }

    /// Opens a shared skill file (or a skill folder) for a look before it's
    /// added. Nothing is written to the library. The caller removes `scratch`
    /// when done.
    public static func unpack(_ file: URL) throws -> (skill: Skill, scratch: URL) {
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent("quickly-import-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        var isFolder: ObjCBool = false
        files.fileExists(atPath: file.path, isDirectory: &isFolder)
        var folder = file
        if !isFolder.boolValue {
            guard ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) ?? 0 < 5_000_000 else {
                throw SkillLoadError(folder: file, message: "That file is too big to be a skill.")
            }
            try run("/usr/bin/ditto", ["-x", "-k", file.path, scratch.path])
            // The archive holds one folder, or the files themselves.
            let contents = (try? files.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil)) ?? []
            folder = contents.first { $0.pathExtension == folderExtension } ?? scratch
        }
        // Only plain files come along: no links, nothing nested, nothing hidden.
        let clean = scratch.appendingPathComponent("skill", isDirectory: true)
        try files.createDirectory(at: clean, withIntermediateDirectories: true)
        let skill = try read(folder).get()
        for name in [manifestName, skill.manifest.entry, "README.md"] {
            let source = folder.appendingPathComponent(name)
            let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values?.isRegularFile == true, values?.isSymbolicLink != true { try files.copyItem(at: source, to: clean.appendingPathComponent(name)) }
        }
        return (try read(clean).get(), scratch)
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
    }

    /// Moves a skill's folder to the Trash.
    public func delete(id: String) throws {
        try FileManager.default.trashItem(at: folder(for: id), resultingItemURL: nil)
    }
}

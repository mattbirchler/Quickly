import Foundation

/// A capability declared by a panel. Values are always a single encoded path
/// segment or query value. The page cannot supply a host or arbitrary headers.
public struct SkillAPI: Codable, Equatable, Sendable {
    public enum Method: String, Codable, Sendable { case GET, POST, PUT, PATCH, DELETE }
    public let name: String
    public let connection: String
    public let method: Method
    public let path: String

    public func resolve(_ parameters: [String: SkillValue]) throws -> String {
        let invalid = APIProblem("Use a relative API path with named values such as /items/{id}?limit={limit}.")
        guard path.hasPrefix("/"), !path.hasPrefix("//"), path.utf8.count <= 1024,
              !path.contains("\\"), !path.contains("#"), !path.contains("%"),
              path.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { throw invalid }
        var result = path
        var used: Set<String> = []
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        for match in path.matches(of: /\{([A-Za-z][A-Za-z0-9_]*)\}/) {
            let key = String(match.1)
            guard let value = parameters[key]?.text, value != ".", value != "..",
                  let encoded = value.addingPercentEncoding(withAllowedCharacters: safe) else {
                throw APIProblem("Missing or invalid request value “\(key)”.")
            }
            let inQuery = match.range.lowerBound > (path.firstIndex(of: "?") ?? path.endIndex)
            if !inQuery && (value.isEmpty || value.contains("/") || value.contains("\\") || value.contains("%")) {
                throw invalid
            }
            result = result.replacingOccurrences(of: String(match.0), with: encoded)
            used.insert(key)
        }
        let segments = result.prefix { $0 != "?" }.split(separator: "/")
        guard used == Set(parameters.keys), !result.contains("{"), !result.contains("}"),
              !result.hasPrefix("//"), !segments.contains("."), !segments.contains("..") else { throw invalid }
        return result
    }

    var valid: Bool {
        let keys = path.matches(of: /\{([A-Za-z][A-Za-z0-9_]*)\}/).map { String($0.1) }
        let sample = Dictionary(uniqueKeysWithValues: Set(keys).map { ($0, SkillValue.string("sample")) })
        return name.range(of: #"^[A-Za-z][A-Za-z0-9_-]{0,47}$"#, options: .regularExpression) != nil
            && connection.range(of: #"^[A-Za-z][A-Za-z0-9 _-]{0,47}$"#, options: .regularExpression) != nil
            && (try? resolve(sample)) != nil
    }
}

public struct WidgetSnapshot: Decodable, Sendable, Equatable {
    public let title: String
    public let value: String
    public let detail: String?
    public let points: [Double]?
    public let inputs: [String: SkillValue]?

    public init(json: String) throws {
        guard json.utf8.count <= 24_000,
              let parsed = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              !parsed.title.isEmpty, parsed.title.count <= 80, !parsed.value.isEmpty, parsed.value.count <= 100,
              (parsed.detail?.count ?? 0) <= 120, (parsed.points?.count ?? 0) <= 366,
              parsed.points?.allSatisfy({ abs($0) < 1e100 }) != false else {
            throw APIProblem("Provide a short widget title, a display string and at most 366 finite points.")
        }
        self = parsed
    }
}

/// Stable identity across edits. The same pin can appear in several Home layouts.
public struct WidgetPin: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let skillID: String
    public let version: String
    public let title: String
    public let arguments: [String: SkillValue]

    public init(id: UUID = UUID(), skillID: String, version: String, title: String, arguments: [String: SkillValue]) {
        self.id = id
        self.skillID = skillID
        self.version = version
        self.title = title
        self.arguments = arguments
    }

    /// A normal pin may reuse a matching variant. An edit always targets the
    /// reviewed pin, even when its inputs change. Never recreate a removed pin.
    public static func updating(_ pins: [Self], replacing original: Self?, skillID: String, version: String,
                                title: String, arguments: [String: SkillValue]) throws -> (pins: [Self], pin: Self) {
        var result = pins
        let index: Int?
        if let original {
            guard skillID == original.skillID, let position = pins.firstIndex(of: original) else {
                throw APIProblem("This widget changed or was removed. Open it again from Home.")
            }
            index = position
        } else {
            index = pins.firstIndex { $0.skillID == skillID && $0.arguments == arguments }
        }
        let pin = Self(id: index.map { pins[$0].id } ?? UUID(), skillID: skillID, version: version,
                       title: title, arguments: arguments)
        if let index { result[index] = pin } else { result.append(pin) }
        return (result, pin)
    }
}

extension Skill {
    public var supportsWidget: Bool {
        manifest.isPanel && !manifest.requestsContext && panelScript == nil && manifest.network?.isEmpty != false
    }
}

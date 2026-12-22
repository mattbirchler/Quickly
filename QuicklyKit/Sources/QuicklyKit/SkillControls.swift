import Foundation

/// Optional presentation hints. Scripts still receive scalar arguments. Lists
/// are JSON strings so paths containing commas, spaces or newlines round-trip.
public enum SkillControl: String, Codable, Sendable {
    case slider, date, time, color, multiple, files
}

public enum SkillContext: String, Codable, Sendable, CaseIterable {
    case finder, clipboard, selection, frontApp, browserURL

    public var title: String {
        switch self {
        case .finder: "Finder selection"
        case .clipboard: "Clipboard text"
        case .selection: "Selected text"
        case .frontApp: "Frontmost app"
        case .browserURL: "Current browser URL"
        }
    }
}

public struct SkillCondition: Codable, Sendable, Equatable {
    public let field: String
    public let equals: SkillValue
    public init(field: String, equals: SkillValue) {
        self.field = field
        self.equals = equals
    }
}

extension SkillParameter {
    public var sources: [SkillContext] {
        switch (type, control) {
        case (.string, .files), (.file, _), (.folder, _): [.finder]
        case (.app, _): [.frontApp]
        case (.string, nil): [.clipboard, .selection, .browserURL, .frontApp]
        default: []
        }
    }

    public static func list(_ text: String) -> [String]? {
        guard text.utf8.count <= 32_768 else { return nil }
        return try? JSONDecoder().decode([String].self, from: Data(text.utf8))
    }

    public static func encodeList(_ values: [String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(values)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    public var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = control == .date ? "yyyy-MM-dd" : "HH:mm"
        return formatter
    }

    func controlProblem(in manifest: SkillManifest) -> String? {
        switch control {
        case .slider:
            guard type == .integer || type == .number, let min, let max, min < max,
                  abs(min) < 1e12, abs(max) < 1e12,
                  type != .integer || (min.rounded() == min && max.rounded() == max) else {
                return "a slider needs numeric bounds with min below max and whole bounds for integers"
            }
        case .date, .time, .color, .files:
            guard type == .string else { return "this control needs a string" }
        case .multiple:
            guard type == .string, let values, !values.isEmpty, values.count <= 100,
                  Set(values).count == values.count else { return "multiple needs a string and 1–100 distinct values" }
        case nil: break
        }
        if let context, !sources.contains(context) { return "the context source doesn’t match this field" }
        if context != nil && self.default != nil { return "context must be chosen on the card and can’t have a default" }
        if let visibleWhen {
            guard let parent = manifest.parameter(named: visibleWhen.field),
                  parent.type == .choice || parent.type == .boolean,
                  parent.visibleWhen == nil, parent.advanced != true,
                  case .success = parent.check(visibleWhen.equals) else {
                return "visibleWhen must match an always visible enum or boolean"
            }
        }
        if let suggestions, !suggestions.isEmpty {
            guard suggestions.count <= 8, [.number, .integer, .duration, .string].contains(type),
                  control == nil || control == .color || control == .slider,
                  Set(suggestions.map(\.text)).count == suggestions.count,
                  suggestions.allSatisfy({ (try? check($0).get()) != nil }) else { return "invalid quick choices" }
        }
        if remember == true, ![.number, .integer, .duration, .choice, .boolean].contains(type) && control != .color {
            return "only numbers, durations, choices, colors and switches can be remembered"
        }
        if let previewName, previewName.utf8.count > 512 { return "previewName is too long" }
        if previewName != nil && control != .files && type != .file { return "previewName needs files" }
        return nil
    }

    func stringProblem(_ text: String) -> String? {
        switch control {
        case .date, .time:
            let formatter = dateFormatter
            guard let date = formatter.date(from: text), formatter.string(from: date) == text else {
                return control == .date ? "must be a date like 2026-12-31" : "must be a time like 14:30"
            }
        case .color:
            if text.range(of: #"^#[0-9a-fA-F]{6}$"#, options: .regularExpression) == nil { return "must be a #RRGGBB color" }
        case .multiple, .files:
            guard let items = Self.list(text), !items.isEmpty, items.count <= 100, Set(items).count == items.count else {
                return "must be a list of 1–100 distinct items"
            }
            if control == .multiple {
                let allowed = Set(values ?? [])
                if !items.allSatisfy(allowed.contains) { return "contains an unknown option" }
            } else {
                for item in items {
                    var directory: ObjCBool = false
                    guard item.hasPrefix("/"), !item.utf8.contains(0),
                          FileManager.default.fileExists(atPath: item, isDirectory: &directory), !directory.boolValue else {
                        return "must contain only existing files"
                    }
                }
            }
        default: break
        }
        return nil
    }

    /// Display-only template. No script or shell interpolation during review.
    public func preview(for url: URL, index: Int, fields: [String: String]) -> String? {
        guard let previewName else { return nil }
        var result = previewName
        for match in previewName.matches(of: /\{([a-z0-9_]+)\}/).reversed() {
            let key = String(match.1)
            let replacement: String
            switch key {
            case "stem": replacement = url.deletingPathExtension().lastPathComponent
            case "ext": replacement = url.pathExtension
            case "index": replacement = String(index + 1)
            default:
                guard let field = fields[key], !field.isEmpty else { return nil }
                replacement = field
            }
            result.replaceSubrange(match.range, with: replacement.prefix(255))
        }
        return result
    }
}

extension SkillManifest {
    public var requestsContext: Bool { parameters.contains { $0.context != nil } }

    /// The input this skill was made to take selected text in.
    public var selectionField: SkillParameter? { parameters.first { $0.context == .selection } }

    /// Where selected text goes when the person asks for that: the input made
    /// for it, or else the first one that takes any text.
    public var textField: SkillParameter? {
        selectionField ?? parameters.first { $0.sources.contains(.selection) && $0.context != .browserURL && $0.context != .frontApp }
    }

    public func isVisible(_ parameter: SkillParameter, in raw: [String: SkillValue]) -> Bool {
        guard let rule = parameter.visibleWhen else { return true }
        guard let parent = self.parameter(named: rule.field) else { return false }
        let given = raw[parent.name].flatMap { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        guard let value = given ?? parent.default, case .success(let actual) = parent.check(value),
              case .success(let expected) = parent.check(rule.equals) else { return false }
        return actual == expected
    }
}

import Foundation

/// One value a text parameter can take, as a live panel found it: a show's
/// slug and its title, a project's id and its name.
public struct KnownValue: Codable, Equatable, Sendable {
    public var value: String
    public var label: String

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

/// The values panels have reported for their text parameters, by skill and
/// parameter. A router can't tell that "Comfort Zone" is a show and not an
/// episode unless something tells it what the shows are.
public enum KnownValues {
    public static let limit = 50
    public static let maxLength = 120

    /// What a panel sent to `quickly.options`, cleaned: only a declared text
    /// parameter, trimmed, short, no duplicates. Nil when it isn't usable.
    public static func sanitize(_ raw: Any?, parameter: String, in manifest: SkillManifest) -> [KnownValue]? {
        guard let declared = manifest.parameters.first(where: { $0.name == parameter }), declared.type == .string,
              declared.context == nil, let list = raw as? [Any] else { return nil }
        var seen = Set<String>()
        var values: [KnownValue] = []
        for item in list {
            let value: String, label: String
            if let text = item as? String {
                value = text
                label = text
            } else if let pair = item as? [String: Any], let text = pair["value"] as? String {
                value = text
                label = pair["label"] as? String ?? text
            } else { continue }
            let cleanValue = clean(value), cleanLabel = clean(label)
            guard !cleanValue.isEmpty, seen.insert(cleanValue.lowercased()).inserted else { continue }
            values.append(KnownValue(value: cleanValue, label: cleanLabel.isEmpty ? cleanValue : cleanLabel))
            if values.count == limit { break }
        }
        return values
    }

    private static func clean(_ text: String) -> String {
        String(text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ").prefix(maxLength))
    }

    /// A copy of the manifest for routing, with each text parameter's known
    /// values added to its suggestions and labels. The saved manifest, and
    /// so the skill's fingerprint, never changes.
    public static func apply(_ known: [String: [KnownValue]], to manifest: SkillManifest) -> SkillManifest {
        guard !known.isEmpty else { return manifest }
        var copy = manifest
        for index in copy.parameters.indices {
            let parameter = copy.parameters[index]
            guard parameter.type == .string, parameter.context == nil, let values = known[parameter.name], !values.isEmpty else { continue }
            var suggestions = parameter.suggestions ?? []
            var labels = parameter.labels ?? [:]
            for item in values {
                if !suggestions.contains(.string(item.value)) { suggestions.append(.string(item.value)) }
                // A label marks a value as known, even when it reads the same.
                labels[item.value] = item.label
            }
            copy.parameters[index].suggestions = suggestions
            copy.parameters[index].labels = labels
        }
        return copy
    }

    /// The known values of a text parameter: suggestions that carry a
    /// label. A plain suggestion like "latest" is a hint, not a name.
    static func listed(for parameter: SkillParameter) -> [KnownValue] {
        guard parameter.type == .string else { return [] }
        return (parameter.suggestions ?? []).compactMap { suggestion in
            guard case .string(let value) = suggestion, !value.isEmpty, let label = parameter.labels?[value] else { return nil }
            return KnownValue(value: value, label: label)
        }
    }

    /// True when the request names one of the skill's known values.
    public static func isNamed(in request: String, by skill: SkillManifest) -> Bool {
        skill.parameters.contains { parameter in
            parameter.context == nil && mentioned(in: request, values: listed(for: parameter)) != nil
        }
    }

    /// The known value a piece of text means, by value or label, ignoring
    /// case, spaces and punctuation: "comfort zone" is "comfort-zone".
    static func match(_ text: String, in values: [KnownValue]) -> KnownValue? {
        let said = squash(text)
        guard !said.isEmpty else { return nil }
        return values.first { squash($0.value) == said || squash($0.label) == said }
    }

    /// The known value a request names, the longest when several fit.
    /// Single letters and numbers are too easy to find by accident.
    static func mentioned(in request: String, values: [KnownValue]) -> KnownValue? {
        let words = " " + request.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        func spaced(_ text: String) -> String {
            " " + text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        }
        var best: (KnownValue, Int)?
        for item in values {
            for form in [item.label, item.value] {
                let phrase = spaced(form)
                let length = squash(form).count
                guard length >= 3, !squash(form).allSatisfy(\.isNumber), words.contains(phrase) else { continue }
                if length > best?.1 ?? 0 { best = (item, length) }
            }
        }
        return best?.0
    }

    static func squash(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

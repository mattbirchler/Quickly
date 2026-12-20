import Foundation

extension SkillManifest {
    /// A row can match a few letters or fragments from unrelated examples.
    /// Only resolve the requests whose arguments we can account for locally.
    /// An empty dictionary is an explicit request for the saved settings.
    public func directArguments(for request: String, selected: Bool) -> [String: SkillValue]? {
        let query = SkillRouter.searchPhrase(request)
        if query.isEmpty { return selected && request.trimmingCharacters(in: .whitespaces).isEmpty ? [:] : nil }
        guard !SkillRouter.isQuestion(request) else { return nil }
        let name = SkillRouter.searchPhrase(title)
        if query == name { return [:] }
        let example = examples.contains { SkillRouter.searchPhrase($0) == query }
        if parameters.isEmpty && example { return [:] }

        if parameters.count == 1, let field = parameters.first, field.type == .choice, let values = field.values {
            func arguments(_ value: String) -> [String: SkillValue] { [field.name: .string(value)] }
            let matches = values.filter { value in
                var phrases = [summary(for: arguments(value))]
                if let label = field.labels?[value] { phrases.append(label) }
                // A bare choice like "on" only makes sense after picking the skill.
                if !selected && query == SkillRouter.searchPhrase(value) { return false }
                if selected {
                    phrases += [value, field.controlTitle(for: value), value + " " + field.displayLabel]
                }
                return phrases.contains { SkillRouter.searchPhrase($0) == query }
            }
            if matches.count == 1 { return arguments(matches[0]) }
            if !matches.isEmpty { return nil }

            // Examples are natural-language requests, not aliases for the
            // default. "Toggle dark mode" and "turn on dark mode" differ.
            if example {
                let words = Set(query.split(separator: " ").map(String.init))
                guard words.isDisjoint(with: ["not", "never", "don't", "don’t", "except", "without"]) else { return nil }
                let mentioned = values.filter { words.contains($0.lowercased()) }
                if let toggle = values.first(where: { $0.lowercased() == "toggle" }),
                   query.hasPrefix("toggle ") || (words.contains("between") && mentioned.count == 2) {
                    return arguments(toggle)
                }
                if mentioned.count == 1, !words.contains("off") || mentioned[0].lowercased() == "off" {
                    return arguments(mentioned[0])
                }
            }
        }
        // A deliberate pick while typing the name, e.g. "tea ti".
        if selected, name.hasPrefix(query), !example { return [:] }
        return nil
    }

    /// Resolve remembered controls and defaults exactly as the card does.
    /// Inferred high-risk actions must still have every argument supplied.
    public func automaticArguments(_ explicit: [String: SkillValue], remembered: [String: String],
                                   risk: SkillRisk, confidence: Double, direct: Bool) -> [String: SkillValue]? {
        guard !requestsContext, confidence >= 0.9 else { return nil }
        if risk == .high, direct || parameters.contains(where: { explicit[$0.name] == nil }) { return nil }
        var values = explicit
        for parameter in parameters where parameter.remember == true && values[parameter.name] == nil {
            if let text = remembered[parameter.name], case .success(let value) = parameter.check(.string(text)) {
                values[parameter.name] = value
            }
        }
        guard case .success(let checked) = validate(values) else { return nil }
        for field in parameters where isVisible(field, in: checked) && checked[field.name] == nil {
            guard field.required == false, field.control != .files, field.control != .multiple else { return nil }
        }
        return checked
    }
}

extension SkillRouter {
    public static func searchPhrase(_ request: String) -> String {
        request.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
    }
}

import Foundation

/// What a typed request says about one skill, worked out on this Mac with
/// no model: the values it names and the sentence they make.
public struct InlineMatch: Equatable, Sendable {
    /// Only the values the request states. Defaults are left to the run.
    public var arguments: [String: SkillValue]
    /// "Set the volume to 30".
    public var summary: String

    public init(arguments: [String: SkillValue], summary: String) {
        self.arguments = arguments
        self.summary = summary
    }
}

extension SkillManifest {
    private static let fillerWords: Set<String> = ["the", "a", "an", "my", "to", "in", "on", "of", "for", "and", "me", "please",
                                                   "this", "it", "is", "at", "percent", "%"]

    /// Reads numbers, lengths of time and choice words out of a request
    /// like "volume 30" or "sleep my mac in 20 minutes". Returns nil unless
    /// every part of the request is accounted for: the values go to
    /// parameters, and the remaining words all appear in the skill's title,
    /// examples or choices. Anything less clear is left to the router.
    ///
    /// - Parameter topicRequired: false when the skill was already chosen
    ///   by an alias, so the request may be nothing but values.
    public func inlineMatch(for request: String, topicRequired: Bool = true) -> InlineMatch? {
        guard !SkillRouter.isQuestion(request) else { return nil }
        let words = request.lowercased().split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.!?:")) }.filter { !$0.isEmpty }
        guard !words.isEmpty, words.count <= 16 else { return nil }
        var used = Set<Int>()
        var arguments: [String: SkillValue] = [:]
        // "shut down in 40 minutes" names the skill by its own choice. "on 5" doesn't.
        var namedByChoice = false
        let open = parameters.filter { $0.context == nil && $0.control != .files && $0.control != .multiple }

        // Choices: a value, its label or its short title, as whole words.
        for parameter in open where parameter.type == .choice {
            var found: [String: Range<Int>] = [:]
            for value in parameter.values ?? [] {
                let phrases = [value, parameter.labels?[value] ?? "", parameter.controlLabels?[value] ?? ""]
                    .map { $0.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }.filter { !$0.isEmpty }
                for phrase in phrases.sorted(by: { $0.count > $1.count }) {
                    guard phrase.count <= words.count else { continue }
                    if let start = (0...(words.count - phrase.count)).first(where: { start in
                        Array(words[start..<start + phrase.count]) == phrase && used.isDisjoint(with: start..<start + phrase.count)
                    }) {
                        found[value] = start..<start + phrase.count
                        break
                    }
                }
            }
            // Two values named ("toggle dark mode") is a sentence for the router, not a pick.
            if found.count > 1 { return nil }
            if let (value, range) = found.first {
                arguments[parameter.name] = .string(value)
                used.formUnion(range)
                if words[range].joined().count >= 5 { namedByChoice = true }
            }
        }

        // Amounts: "30", "forty", "20 minutes", "an hour and a half".
        var amounts: [(range: Range<Int>, text: String)] = []
        var index = 0
        while index < words.count {
            var matched = 0
            for length in stride(from: min(6, words.count - index), to: 0, by: -1) {
                let range = index..<index + length
                guard used.isDisjoint(with: range), !["a", "an", "and", "in", "for", "of"].contains(words[index]),
                      !["and", "in", "for", "of"].contains(words[index + length - 1]) else { continue }
                let span = words[range].joined(separator: " ")
                guard DurationParser.seconds(from: span) != nil
                        || NumberWords.value(of: span.replacingOccurrences(of: "%", with: "")) != nil else { continue }
                let before = index > 0 ? words[index - 1] : ""
                let after = index + length < words.count ? words[index + length] : ""
                // "at 11 pm" is a clock time, which no number field can take as is.
                if ["am", "pm", "o'clock"].contains(after) || ["at", "until", "till", "by"].contains(before)
                    || span.hasSuffix("am") || span.hasSuffix("pm") { return nil }
                amounts.append((range, span))
                matched = length
                break
            }
            index += max(1, matched)
        }
        let numeric = open.filter { [.integer, .number, .duration].contains($0.type) }
        if !numeric.isEmpty, !amounts.isEmpty {
            // One amount and one place to put it. More of either is a guess.
            guard numeric.count == 1, amounts.count == 1,
                  let value = ArgumentReader.value(from: amounts[0].text, for: numeric[0]) else { return nil }
            arguments[numeric[0].name] = value
            used.formUnion(amounts[0].range)
        }
        guard !arguments.isEmpty else { return nil }

        let topic = words.indices.filter { !used.contains($0) }.map { words[$0] }.filter { !Self.fillerWords.contains($0) }
        if topic.isEmpty {
            if topicRequired && !namedByChoice { return nil }
        } else {
            let choices = parameters.flatMap { $0.labels.map { Array($0.values) } ?? [] }
            let text = ([title] + examples + choices).joined(separator: "\n").lowercased()
            guard topic.allSatisfy({ text.contains($0) }) else { return nil }
        }
        return InlineMatch(arguments: arguments, summary: summary(for: arguments))
    }
}

import Foundation

/// What a typed request says about one skill, worked out on this Mac with
/// no model: the values it names and the sentence they make.
public struct InlineMatch: Equatable, Sendable {
    /// Only the values the request states. Defaults are left to the run.
    public var arguments: [String: SkillValue]
    /// "Set the volume to 30".
    public var summary: String
    /// Where in the request each value was read from, in reading order.
    public var spans: [InlineSpan]

    public init(arguments: [String: SkillValue], summary: String, spans: [InlineSpan] = []) {
        self.arguments = arguments
        self.summary = summary
        self.spans = spans
    }
}

/// The words of a request that state one value: "20 minutes" in "sleep in
/// 20 minutes". Counted the way a text field counts, in UTF-16 units.
public struct InlineSpan: Equatable, Sendable {
    public var parameter: String
    public var location: Int
    public var length: Int

    public init(parameter: String, location: Int, length: Int) {
        self.parameter = parameter
        self.location = location
        self.length = length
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
        let tokens = Self.tokens(of: request)
        let words = tokens.map { $0.word }
        guard !words.isEmpty, words.count <= 16 else { return nil }
        var spans: [InlineSpan] = []
        func note(_ parameter: String, _ range: Range<Int>) {
            let place = NSRange(tokens[range.lowerBound].range.lowerBound..<tokens[range.upperBound - 1].range.upperBound, in: request)
            spans.append(InlineSpan(parameter: parameter, location: place.location, length: place.length))
        }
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
                note(parameter.name, range)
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
            // "an hour": the article belongs to the amount it's said with.
            var said = amounts[0].range
            if said.lowerBound > 0, ["a", "an"].contains(words[said.lowerBound - 1]), !used.contains(said.lowerBound - 1) {
                said = said.lowerBound - 1..<said.upperBound
                used.insert(said.lowerBound)
            }
            note(numeric[0].name, said)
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
        return InlineMatch(arguments: arguments, summary: summary(for: arguments), spans: spans.sorted { $0.location < $1.location })
    }

    /// The request's words in lowercase, without the punctuation around
    /// them, each with its place in the request.
    private static func tokens(of request: String) -> [(word: String, range: Range<String.Index>)] {
        let edges: Set<Character> = [",", ".", "!", "?", ":"]
        var found: [(word: String, range: Range<String.Index>)] = []
        var index = request.startIndex
        while index < request.endIndex {
            guard !request[index].isWhitespace else { index = request.index(after: index); continue }
            var end = index
            while end < request.endIndex, !request[end].isWhitespace { end = request.index(after: end) }
            var piece = request[index..<end]
            while let first = piece.first, edges.contains(first) { piece = piece.dropFirst() }
            while let last = piece.last, edges.contains(last) { piece = piece.dropLast() }
            if !piece.isEmpty { found.append((piece.lowercased(), piece.startIndex..<piece.endIndex)) }
            index = end
        }
        return found
    }
}

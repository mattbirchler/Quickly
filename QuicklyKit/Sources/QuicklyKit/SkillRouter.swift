import Foundation

/// What a router model says about a request.
public struct RouterDecision: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A saved skill does this.
        case reuse
        /// A saved skill nearly does this, but lacks an option.
        case extend
        /// Nothing saved fits.
        case build
        /// It's a question, not something to do.
        case answer
    }

    public var decision: Kind
    public var skillID: String
    /// Argument text copied out of the request, by parameter name. The app
    /// turns the text into typed values; the model does no arithmetic.
    public var arguments: [String: String]
    public var confidence: Double

    public init(decision: Kind, skillID: String = "", arguments: [String: String] = [:], confidence: Double = 1) {
        self.decision = decision
        self.skillID = skillID
        self.arguments = arguments
        self.confidence = confidence
    }
}

/// Anything that can match a request to a saved skill: Apple's on-device
/// model, a local Ollama model, or Claude.
public protocol SkillRouterModel: Sendable {
    var name: String { get }
    func route(request: String, candidates: [SkillManifest]) async throws -> RouterDecision
}

/// What the app does with a request after the router has spoken and the
/// app has checked its work.
public enum Routed: Equatable, Sendable {
    /// Show the card. `missing` are parameters the request didn't give.
    case reuse(skillID: String, arguments: [String: SkillValue], missing: [String], confidence: Double)
    /// Not sure enough to pick: let the user choose.
    case choose([String])
    case extend(skillID: String)
    case build
    case answer
}

public enum SkillRouter {
    public static let confidenceToPick = 0.7

    /// The skills most likely to fit, best first. The on-device model's
    /// context is small, so it only sees these.
    public static func candidates(for request: String, in skills: [SkillManifest], limit: Int = 8) -> [SkillManifest] {
        guard skills.count > limit else { return skills }
        let words = Set(tokens(request))
        let scored = skills.enumerated().map { index, skill -> (Int, Int) in
            let title = Set(tokens(skill.title + " " + skill.description))
            let examples = skill.examples.map { Set(tokens($0)).intersection(words).count }.max() ?? 0
            return (index, title.intersection(words).count * 2 + examples * 3)
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(limit).map { skills[$0.0] }
    }

    private static func squash(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// "what is…", "how do I…", anything ending in a question mark. Not
    /// "can you…" or "could you…", which are polite requests.
    public static func isQuestion(_ request: String) -> Bool {
        let lower = request.lowercased().trimmingCharacters(in: .whitespaces)
        let first = lower.split(separator: " ").first.map(String.init) ?? ""
        if ["can", "could", "would", "will", "please"].contains(first) { return false }
        return lower.hasSuffix("?") || ["what", "what's", "whats", "why", "how", "who", "who's", "when", "where", "which"].contains(first)
    }

    private static let stopWords: Set<String> = ["the", "a", "an", "my", "to", "in", "on", "of", "for", "and", "me", "please", "this", "it", "is", "at"]

    /// The words of a request that say what it's about: no numbers, and
    /// plurals folded together ("minutes" and "minute").
    static func topicWords(_ text: String) -> Set<String> {
        Set(tokens(text).filter { $0.count > 2 && !$0.allSatisfy(\.isNumber) }.map { $0.hasSuffix("s") && $0.count > 3 ? String($0.dropLast()) : $0 })
    }

    /// A second opinion on a model's pick, from the words alone. Returns
    /// another skill's id when its title and examples share clearly more
    /// of the request's words than the chosen skill's do. "10-minute
    /// timer" belongs to the skill called Tea timer, not to one that
    /// merely mentions minutes.
    public static func betterMatch(than chosenID: String, for request: String, in candidates: [SkillManifest]) -> String? {
        let words = topicWords(request)
        guard !words.isEmpty else { return nil }
        func score(_ skill: SkillManifest) -> Int {
            let title = topicWords(skill.title)
            let rest = topicWords(skill.description + " " + skill.examples.joined(separator: " "))
            return words.reduce(0) { $0 + (title.contains($1) ? 2 : rest.contains($1) ? 1 : 0) }
        }
        guard let chosen = candidates.first(where: { $0.id == chosenID }) else { return nil }
        let mine = score(chosen)
        let best = candidates.filter { $0.id != chosenID }.map { ($0.id, score($0)) }.max { $0.1 < $1.1 }
        guard let best, best.1 >= mine + 2 else { return nil }
        return best.0
    }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !stopWords.contains($0) }
    }

    public static let instructions = """
    You match a request typed into a Mac launcher to one of the user's saved skills.

    Decide:
    - reuse: one of the listed skills does what the request asks. Give its id.
    - extend: a listed skill is about the same thing but can't do what is asked, because it lacks an option \
    (for example it takes a number of minutes and the request gives a clock time). Give its id.
    - build: no listed skill does this. When unsure between reuse and build, choose build.
    - answer: general knowledge. For a question about personal data, reuse a matching connected skill
      marked API, even if the question has a question mark. Never guess an answer about a private account.

    For reuse, also give the arguments: for each of the skill's parameters that the request mentions, copy the words \
    from the request ("forty minutes", "an hour and a half", "50"). For a parameter with a fixed list of values, give \
    the one value from the list that the request means. When the request names one of a parameter's known values, \
    give it to that parameter and no other. Leave out parameters the request doesn't mention. \
    Don't invent values and don't do arithmetic.

    Asking to add, make or pin a widget for something a listed skill shows is reuse of that skill: every panel skill \
    can pin its results to Home already.

    confidence is how sure you are of the decision, from 0 to 1.

    Examples, for a library with a skill "set-volume" (parameter: level, a number) and a skill "wifi" \
    (parameter: state, one of: on, off):
    - "volume to fifty percent" is reuse set-volume with level "fifty percent".
    - "kill the wifi" is reuse wifi with state "off".
    - "mute the mac" is reuse set-volume with level "0".
    - "raise the volume every morning at 9" is extend set-volume: the skill has no schedule.
    - "eject all external drives" is build: no skill is about drives.
    - "what is my wifi password" is answer.
    - "add a widget for the wifi state" is reuse wifi: pinning is built in.
    """

    /// The request and the candidates, as every model is given them.
    public static func prompt(request: String, candidates: [SkillManifest]) -> String {
        var text = "Saved skills:\n"
        for skill in candidates {
            text += "\n- id: \(skill.id)\n  does: \(skill.title). \(skill.description)\n"
            if skill.connected { text += "  API: " + Set((skill.requests ?? []).map(\.connection)).sorted().joined(separator: ", ") + "\n" }
            if !skill.parameters.isEmpty {
                text += "  parameters: " + skill.parameters.map { parameter in
                    if parameter.context != nil || parameter.control == .files || parameter.control == .multiple {
                        return "\(parameter.name) (chosen on the review card, omit this argument)"
                    }
                    return switch parameter.type {
                    case .choice: "\(parameter.name) (one of: \((parameter.values ?? []).joined(separator: ", ")))"
                    case .integer, .number: "\(parameter.name) (a number)"
                    case .duration: "\(parameter.name) (a length of time)"
                    case .boolean: "\(parameter.name) (true or false)"
                    default:
                        // Real values, so a name can be told apart from other text.
                        KnownValues.listed(for: parameter).isEmpty ? "\(parameter.name) (text)"
                            : "\(parameter.name) (text, known values: " + KnownValues.listed(for: parameter).prefix(12).map { "\"\($0.label)\"" }.joined(separator: ", ") + ")"
                    }
                }.joined(separator: "; ") + "\n"
            }
            if !skill.examples.isEmpty {
                text += "  examples: " + skill.examples.prefix(4).joined(separator: " | ") + "\n"
            }
        }
        return text + "\nRequest: \(request)"
    }

    /// Checks a model's decision before anything is shown. A skill id that
    /// doesn't exist, or a guess the model isn't sure of, never becomes a card.
    public static func resolve(_ decision: RouterDecision, request: String, candidates: [SkillManifest]) -> Routed {
        var decision = decision
        // A request that names one of a skill's known values, a show it
        // reported, is about that skill, whatever kind the model said.
        let named = candidates.filter { KnownValues.isNamed(in: request, by: $0) }
        if decision.decision != .reuse || decision.confidence < confidenceToPick,
           let skill = named.first(where: { $0.id == decision.skillID }) ?? (named.count == 1 ? named[0] : nil),
           skill.connected || !isQuestion(request) {
            if skill.id != decision.skillID { decision.arguments = [:] }
            // The model may have given nothing. One number parameter and one
            // amount in the request can only go together.
            let numbers = skill.parameters.filter { [.integer, .number, .duration].contains($0.type) && $0.context == nil }
            let amounts = ArgumentReader.amounts(in: request)
            if numbers.count == 1, amounts.count == 1, decision.arguments[numbers[0].name] == nil {
                decision.arguments[numbers[0].name] = amounts[0]
            }
            decision = RouterDecision(decision: .reuse, skillID: skill.id, arguments: decision.arguments,
                                      confidence: max(decision.confidence, 0.8))
        }
        // Small models mix up "nothing fits" and "it's a question". The
        // shape of the request settles it.
        let question = isQuestion(request)
        switch decision.decision {
        case .build, .answer: return question ? .answer : .build
        case .reuse where question && !candidates.contains(where: { $0.id == decision.skillID && $0.connected }): return .answer
        case .extend:
            return candidates.contains { $0.id == decision.skillID } ? .extend(skillID: decision.skillID) : .build
        case .reuse:
            guard let skill = candidates.first(where: { $0.id == decision.skillID }) else { return .build }
            if decision.confidence < confidenceToPick {
                let others = candidates.filter { $0.id != skill.id }.prefix(1).map(\.id)
                return .choose([skill.id] + others)
            }
            var arguments: [String: SkillValue] = [:]
            var missing: [String] = []
            let said = squash(request)
            let spoken = ArgumentReader.amounts(in: request)
            let given = assignKnownValues(decision.arguments, request: request, skill: skill)
            for parameter in skill.parameters {
                guard parameter.context == nil, parameter.control != .files, parameter.control != .multiple,
                      var text = given[parameter.name], !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                    missing.append(parameter.name)
                    continue
                }
                switch parameter.type {
                case .choice:
                    // If the model named a value the request doesn't, and the
                    // request names another one, the request wins.
                    let mentioned = (parameter.values ?? []).compactMap { value in said.range(of: squash(value)).map { (value, $0.lowerBound) } }
                    if !said.contains(squash(text)), let first = mentioned.min(by: { $0.1 < $1.1 }) { text = first.0 }
                case .integer, .number, .duration:
                    // A number has to come from the request. If the model did
                    // the arithmetic or made one up, read the request's own
                    // words instead, when there's exactly one amount in it.
                    if !said.contains(squash(text)) {
                        // "this month" states no number at all: leave it to the card.
                        if spoken.isEmpty && !ArgumentReader.statesANumber(request) {
                            missing.append(parameter.name)
                            continue
                        }
                        guard spoken.count == 1 else { return .extend(skillID: skill.id) }
                        text = spoken[0]
                    }
                default:
                    if let known = KnownValues.match(text, in: KnownValues.listed(for: parameter)) {
                        arguments[parameter.name] = .string(known.value)
                        continue
                    }
                    if !said.contains(squash(text)) { return .build }
                }
                guard let value = ArgumentReader.value(from: text, for: parameter) else {
                    // The request gives this parameter something the skill
                    // can't take ("11 pm" for a number of minutes): the
                    // skill is close, but it doesn't do this.
                    return parameter.type == .string ? .build : .extend(skillID: skill.id)
                }
                arguments[parameter.name] = value
            }
            return .reuse(skillID: skill.id, arguments: arguments, missing: missing, confidence: decision.confidence)
        }
    }
}

extension SkillRouter {
    /// When the request names a known value of a text parameter, that
    /// parameter gets it, even if the model left it out or gave the same
    /// words to another parameter ("comfort zone" as an episode).
    static func assignKnownValues(_ arguments: [String: String], request: String, skill: SkillManifest) -> [String: String] {
        var result = arguments
        for parameter in skill.parameters where parameter.context == nil {
            let values = KnownValues.listed(for: parameter)
            guard !values.isEmpty, let named = KnownValues.mentioned(in: request, values: values) else { continue }
            let forms = [KnownValue(value: named.value, label: named.label)]
            for (other, text) in arguments where other != parameter.name && KnownValues.match(text, in: forms) != nil {
                result[other] = nil
            }
            if KnownValues.match(result[parameter.name] ?? "", in: values) == nil { result[parameter.name] = named.value }
        }
        return result
    }

    /// The text of a request that asks for a widget, without the asking:
    /// "add a widget for comfort zone downloads" is "comfort zone downloads".
    /// Nil when the request isn't about a widget. Pinning is part of every
    /// panel, so a model shouldn't take "widget" as a missing feature.
    public static func widgetCore(of request: String) -> String? {
        let lower = request.lowercased()
        let pattern = #"^\s*(?:please\s+)?(?:(?:add|make|create|pin|put|give me|show)\s+)?(?:(?:a|an|the|me a|new)\s+)?(?:home\s+)?widget\s+(?:for|of|with|showing|that shows)\s+(.+?)(?:\s+(?:to|on)\s+(?:my\s+)?home)?\s*$|^\s*(?:pin|put)\s+(.+?)\s+(?:to|on)\s+(?:my\s+)?home(?:\s+as\s+a\s+widget)?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)) else { return nil }
        for group in 1...2 {
            let range = match.range(at: group)
            if range.location != NSNotFound, let swiftRange = Range(range, in: request) {
                let core = request[swiftRange].trimmingCharacters(in: .whitespacesAndNewlines)
                return core.isEmpty ? nil : core
            }
        }
        return nil
    }
}

/// Turns the words a model copied out of a request into a typed value.
public enum ArgumentReader {
    /// True when the request has a digit or a number word in it.
    public static func statesANumber(_ request: String) -> Bool {
        if request.contains(where: \.isNumber) { return true }
        let words = request.lowercased().split { !$0.isLetter }.map(String.init)
        return words.contains { !["a", "an"].contains($0) && NumberWords.value(of: $0) != nil }
    }

    /// The amounts a request states, as its own words: "half an hour",
    /// "1h30m", "40". Clock times ("at 11 pm", "until 3:30") aren't amounts.
    public static func amounts(in request: String) -> [String] {
        let words = request.lowercased().split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.!?")) }
        var found: [String] = []
        var index = 0
        while index < words.count {
            var matched = 0
            for length in stride(from: min(6, words.count - index), to: 0, by: -1) {
                let span = words[index..<index + length].joined(separator: " ")
                // A span has to start and end on something that counts.
                guard !["a", "an", "and", "in", "for", "of"].contains(words[index]), !["and", "in", "for", "of"].contains(words[index + length - 1]) else { continue }
                if DurationParser.seconds(from: span) != nil || NumberWords.value(of: span.replacingOccurrences(of: "%", with: "")) != nil {
                    let before = index > 0 ? words[index - 1] : ""
                    let after = index + length < words.count ? words[index + length] : ""
                    let isClock = ["am", "pm", "o'clock"].contains(after) || ["at", "until", "till", "by"].contains(before)
                        || span.hasSuffix("am") || span.hasSuffix("pm")
                    if !isClock { found.append(span) } else { found.append("") }
                    matched = length
                    break
                }
            }
            index += max(1, matched)
        }
        // A clock time in the request means the amounts can't be trusted to be the whole story.
        return found.contains("") ? [] : found
    }

    public static func value(from text: String, for parameter: SkillParameter) -> SkillValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var candidates: [SkillValue] = [.string(trimmed)]
        switch parameter.type {
        case .integer, .number:
            let lower = trimmed.lowercased()
            // "an hour and a half" for a parameter counted in minutes is 90.
            if let seconds = DurationParser.seconds(from: lower) {
                let unit = parameter.name.lowercased() + " " + (parameter.label ?? "").lowercased()
                let per: Double? = unit.contains("second") ? 1 : unit.contains("minute") ? 60 : unit.contains("hour") ? 3600 : unit.contains("day") ? 86_400 : nil
                if let per {
                    candidates.insert(.number(Double(seconds) / per), at: 0)
                } else if let spoken = NumberWords.value(of: lower.split(separator: " ").dropLast().joined(separator: " ")) {
                    // "ten seconds" for a parameter that doesn't name its unit: the number as said.
                    candidates.insert(.number(spoken), at: 0)
                }
            } else if let number = NumberWords.value(of: lower.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: " percent", with: "")) {
                candidates.insert(.number(number), at: 0)
            }
        case .choice:
            // "Shut down" for the value "shutdown".
            if let match = parameter.labels?.first(where: { $0.value.caseInsensitiveCompare(trimmed) == .orderedSame })?.key {
                candidates.insert(.string(match), at: 0)
            }
            let squashed = trimmed.lowercased().filter { $0.isLetter || $0.isNumber }
            if let match = parameter.values?.first(where: { $0.lowercased().filter { $0.isLetter || $0.isNumber } == squashed }) {
                candidates.insert(.string(match), at: 0)
            }
        default:
            break
        }
        for candidate in candidates {
            if case .success(let value) = parameter.check(candidate) { return value }
        }
        return nil
    }
}

/// "forty five", "twenty-five", "a hundred and ten", "2.5", "half".
public enum NumberWords {
    private static let small: [String: Double] = [
        "zero": 0, "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
        "eighty": 80, "ninety": 90, "couple": 2, "few": 3,
    ]

    public static func value(of text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces)
        if let number = Double(cleaned.replacingOccurrences(of: ",", with: "")) { return number }
        if cleaned == "half" { return 0.5 }
        let words = cleaned.split { $0 == " " || $0 == "-" }.map(String.init).filter { $0 != "and" }
        guard !words.isEmpty else { return nil }
        var total = 0.0
        var seen = false
        for word in words {
            if let number = small[word] {
                // "a" before "hundred" is the one in "a hundred", not a number by itself.
                total += number
                seen = seen || (word != "a" && word != "an")
            } else if word == "hundred" {
                total = max(1, total) * 100
                seen = true
            } else if word == "thousand" {
                total = max(1, total) * 1000
                seen = true
            } else {
                return nil
            }
        }
        return seen ? total : nil
    }
}

import Foundation

/// What the launcher's field can say back about what was typed, worked out
/// on this Mac with no model: the rest of a name, a value a skill is still
/// missing, and a stated value moved up or down.
public enum FieldSense {
    /// The rest of a title that starts with what was typed: "saf" gives "ari".
    public static func completion(of typed: String, with title: String) -> String? {
        guard !typed.isEmpty, title.count > typed.count,
              title.prefix(typed.count).compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame else { return nil }
        return String(title.dropFirst(typed.count))
    }

    static let leadIns: Set<String> = ["in", "for", "to", "at", "after", "every"]
    static let units = ["second", "minute", "hour", "day", "week"]

    static func plain(_ number: Double) -> String {
        number == number.rounded() && abs(number) < 1e12 ? String(Int(number)) : String(number)
    }

    static func unitWord(_ word: String) -> String? {
        let lower = word.lowercased()
        return units.first { lower == $0 || lower == $0 + "s" }
    }
}

extension SkillManifest {
    /// The one number or length of time a request could state.
    var amountParameter: SkillParameter? {
        let open = parameters.filter {
            $0.context == nil && $0.control != .files && $0.control != .multiple && [.integer, .number, .duration].contains($0.type)
        }
        return open.count == 1 ? open[0] : nil
    }

    /// What to offer after a request that points at this skill but leaves
    /// its amount unsaid: " in 20 minutes" after "sleep my mac". The words
    /// around the number come from the skill's own sentence.
    ///
    /// - Parameters:
    ///   - stated: the values the request already gives.
    ///   - lastRun: the values of the last run, when there was one.
    ///   - topicRequired: false when the skill was already chosen.
    /// - Returns: text to add to the request, which then states the amount.
    public func amountOffer(for request: String, stated: [String: SkillValue], lastRun: [String: SkillValue] = [:],
                            topicRequired: Bool = true) -> String? {
        guard let parameter = amountParameter, stated[parameter.name] == nil, isVisible(parameter, in: stated),
              !topicRequired || !request.trimmingCharacters(in: .whitespaces).isEmpty,
              !ArgumentReader.statesANumber(request) else { return nil }
        var candidates = [lastRun[parameter.name], parameter.default] + (parameter.suggestions ?? []).map(Optional.some)
        candidates = candidates.filter { value in
            guard let value, case .success = parameter.check(value) else { return false }
            return true
        }
        guard let value = candidates.first ?? nil, let number = Double(value.text), number > 0 else { return nil }

        let amount = amountText(number, for: parameter)
        var lead = ""
        let pieces = summaryTemplate.components(separatedBy: "{\(parameter.name)}")
        if pieces.count == 2, let before = pieces[0].split(separator: " ").last.map({ $0.lowercased() }), FieldSense.leadIns.contains(before) {
            lead = before + " "
        }
        let gap = request.isEmpty || request.last?.isWhitespace == true ? "" : " "
        // Only offer what would be understood once it's in the field.
        for offer in [gap + lead + amount, gap + amount] {
            if let match = inlineMatch(for: request + offer, topicRequired: topicRequired), match.arguments[parameter.name] != nil {
                return offer
            }
        }
        return nil
    }

    func amountText(_ number: Double, for parameter: SkillParameter) -> String {
        var amount: String
        if parameter.type == .duration {
            amount = DurationParser.words(for: Int(number))
        } else {
            amount = FieldSense.plain(number)
            // "{action} this Mac in {minutes} minutes": the unit is the word after the value.
            let pieces = summaryTemplate.components(separatedBy: "{\(parameter.name)}")
            let after = pieces.count == 2 ? pieces[1].split(separator: " ").first.map(String.init) ?? "" : ""
            let named = (parameter.name + " " + (parameter.label ?? "")).lowercased()
            if let unit = FieldSense.unitWord(after) ?? FieldSense.units.first(where: named.contains) {
                amount += " " + unit + (number == 1 ? "" : "s")
            } else if after == "%" || after.lowercased() == "percent" {
                amount += "%"
            }
        }
        return amount
    }

    /// The request with one of its stated values moved: "sleep in 20
    /// minutes" up one is "sleep in 21 minutes", and "sleep" on is
    /// "restart". Nil at the end of a range, and whenever the new request
    /// wouldn't read back as the same skill with that value.
    public func step(_ request: String, _ span: InlineSpan, by delta: Int, topicRequired: Bool = true)
        -> (request: String, span: InlineSpan)? {
        guard delta != 0, let parameter = parameter(named: span.parameter),
              let current = inlineMatch(for: request, topicRequired: topicRequired)?.arguments[span.parameter],
              let range = Range(NSRange(location: span.location, length: span.length), in: request) else { return nil }
        let old = String(request[range])
        var new: String
        if parameter.type == .choice {
            guard let values = parameter.values, values.count > 1, let index = values.firstIndex(of: current.text) else { return nil }
            let next = values[((index + delta) % values.count + values.count) % values.count]
            new = (parameter.labels?[next] ?? next).lowercased()
            if old.first?.isUppercase == true { new = new.prefix(1).uppercased() + new.dropFirst() }
        } else {
            // "20 minutes", "50%", "7": the number moves and the rest stays.
            let digits = old.prefix { $0.isNumber || $0 == "." }
            let rest = old.dropFirst(digits.count)
            if let number = Double(digits), !rest.contains(where: \.isNumber) {
                let moved = number + Double(delta)
                guard moved >= 0 else { return nil }
                var tail = String(rest)
                let word = tail.trimmingCharacters(in: .whitespaces)
                if let unit = FieldSense.unitWord(word) {
                    tail = tail.replacingOccurrences(of: word, with: unit + (moved == 1 ? "" : "s"))
                }
                new = FieldSense.plain(moved) + tail
            } else {
                // "forty", "an hour and a half": said again as a number first.
                guard let number = Double(current.text) else { return nil }
                if parameter.type == .duration {
                    let minutes = number / 60
                    guard minutes == minutes.rounded(), minutes + Double(delta) > 0 else { return nil }
                    new = DurationParser.words(for: Int(number) + delta * 60)
                } else {
                    let moved = number + Double(delta)
                    guard moved >= 0 else { return nil }
                    new = FieldSense.plain(moved)
                    let named = (parameter.name + " " + (parameter.label ?? "")).lowercased()
                    let last = old.split(separator: " ").last.map(String.init) ?? ""
                    if DurationParser.seconds(from: old.lowercased()) != nil,
                       let unit = FieldSense.units.first(where: named.contains) ?? FieldSense.unitWord(last) {
                        new += " " + unit + (moved == 1 ? "" : "s")
                    }
                }
            }
        }
        let changed = request.replacingCharacters(in: range, with: new)
        guard let match = inlineMatch(for: changed, topicRequired: topicRequired),
              let value = match.arguments[span.parameter], value != current,
              let place = match.spans.first(where: { $0.parameter == span.parameter }) else { return nil }
        return (changed, place)
    }
}

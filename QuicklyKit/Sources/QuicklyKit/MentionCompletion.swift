import Foundation

/// Local choices for one explicitly named skill. A display name stays in
/// the field and its value goes to the skill. Nothing changes the manifest.
public struct MentionCompletion: Sendable {
    public struct Suggestion: Equatable, Sendable {
        public let title: String
        public let detail: String
        public let symbol: String
        public let isDefault: Bool
        public let isName: Bool
        /// The whole request after the mention, including any earlier values.
        public let request: String

        public func suffix(after typed: String) -> String {
            let words = typed.trimmingCharacters(in: .whitespaces)
            let tail = request.dropFirst(words.count)
            return typed.last?.isWhitespace == true ? String(tail.drop(while: \.isWhitespace)) : String(tail)
        }
    }

    private struct Option: Sendable {
        let field: String
        let title: String
        let value: SkillValue
    }

    private let manifest: SkillManifest
    private let options: [Option]
    private let ambiguous: Set<String>
    /// If a panel supplied names, review any model guess that wasn't an exact local match.
    public let hasNames: Bool

    public init(_ manifest: SkillManifest, known: [String: [KnownValue]]) {
        self.manifest = manifest
        var items: [Option] = []
        for field in manifest.parameters where field.context == nil && field.control == nil {
            if field.type == .string {
                for item in known[field.name] ?? [] where !item.label.isEmpty && !item.value.isEmpty {
                    guard case .success = field.check(.string(item.value)) else { continue }
                    items.append(Option(field: field.name, title: item.label, value: .string(item.value)))
                }
            } else if field.type == .choice {
                for value in field.values ?? [] {
                    let title = field.controlTitle(for: value).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty, !title.contains(where: \.isNewline) else { continue }
                    items.append(Option(field: field.name, title: title, value: .string(value)))
                }
            }
        }
        hasNames = items.contains { manifest.parameter(named: $0.field)?.type == .string }
        // Never silently pick one of two shows with the same title.
        let groups = Dictionary(grouping: items) { $0.title.lowercased() }
        let duplicates = Set(groups.filter { $0.value.count > 1 }.keys)
        ambiguous = duplicates
        options = items.map { item in
            guard duplicates.contains(item.title.lowercased()) else { return item }
            let qualifier = groups[item.title.lowercased()]?.allSatisfy { $0.field == item.field } == true
                ? item.value.text : item.field + " " + item.value.text
            return Option(field: item.field, title: item.title + " (" + qualifier + ")", value: item.value)
        }
    }

    /// Consume whole names before parsing amounts. In “Studio 54 7 days”
    /// the first number belongs to the name. Use UTF-16 offsets for AppKit.
    public func match(_ request: String) -> InlineMatch? {
        var rest = request[...]
        var args: [String: SkillValue] = [:]
        var spans: [InlineSpan] = []
        while !rest.isEmpty {
            let lower = rest.lowercased()
            let matches = options.filter { option in
                let name = option.title.lowercased()
                return lower == name || lower.hasPrefix(name + " ")
            }
            guard let pick = matches.max(by: { $0.title.count < $1.title.count }) else { break }
            guard matches.filter({ $0.title.count == pick.title.count }).count == 1,
                  args[pick.field] == nil else { return nil }
            let title = rest.prefix(pick.title.count)
            spans.append(InlineSpan(parameter: pick.field, location: rest.startIndex.utf16Offset(in: request), length: title.utf16.count))
            args[pick.field] = pick.value
            rest = rest.dropFirst(title.count).drop(while: \.isWhitespace)
        }
        let hasName = manifest.parameters.contains { $0.type == .string && args[$0.name] != nil }
        if !rest.isEmpty {
            guard !isAmbiguous(String(rest)) else { return nil }
            // Leave ordinary phrases like “sleep my Mac” intact. Only
            // remove the prefix when it contains a panel's literal name.
            if !hasName,
               let original = manifest.inlineMatch(for: request, topicRequired: false),
               args.allSatisfy({ original.arguments[$0.key] == $0.value }) {
                args = original.arguments
                spans = original.spans
            } else {
                guard !args.isEmpty, let other = manifest.inlineMatch(for: String(rest), topicRequired: false),
                      args.keys.allSatisfy({ other.arguments[$0] == nil }) else { return nil }
                let start = rest.startIndex.utf16Offset(in: request)
                spans += other.spans.map { InlineSpan(parameter: $0.parameter, location: start + $0.location, length: $0.length) }
                args.merge(other.arguments) { _, value in value }
            }
        }
        guard !args.isEmpty, manifest.parameters.allSatisfy({ args[$0.name] == nil || manifest.isVisible($0, in: args) }) else { return nil }
        guard hasName else {
            return InlineMatch(arguments: args, summary: manifest.summary(for: args), spans: spans)
        }
        let labels = spans.compactMap { span -> String? in
            guard let range = Range(NSRange(location: span.location, length: span.length), in: request) else { return nil }
            return String(request[range])
        }
        return InlineMatch(arguments: args, summary: labels.joined(separator: " · "), spans: spans)
    }

    public func isAmbiguous(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ambiguous.contains { lower == $0 || lower.hasPrefix($0 + " ") }
    }

    /// Offer one field at a time. A panel's names come before its default
    /// view, then a period. Typing a prefix can select a different field.
    public func suggestions(for request: String, match: InlineMatch?, lastRun: [String: SkillValue] = [:],
                            limit: Int = 7) -> [Suggestion] {
        guard limit > 0 else { return [] }
        var base = request
        var parsed = match
        var prefix = ""
        if match == nil, !request.isEmpty {
            // Find the end of the completed part, e.g. “Comfort Zone ” in “Comfort Zone 3”.
            base = ""
            for space in request.indices.reversed().lazy.filter({ request[$0] == " " }).prefix(16) {
                let part = String(request[..<space])
                if let before = self.match(part) {
                    base = part
                    parsed = before
                    break
                }
            }
            prefix = request.dropFirst(base.count).trimmingCharacters(in: .whitespaces).lowercased()
        }
        let args = parsed?.arguments ?? [:]
        let fields = manifest.parameters.filter {
            $0.context == nil && args[$0.name] == nil && manifest.isVisible($0, in: args)
        }
        let names = fields.filter { $0.type == .string && $0.control == nil }
        let choices = fields.filter { $0.type == .choice }
        let amount = manifest.amountParameter.flatMap { fields.contains($0) ? $0 : nil }
        let leading = choices.filter { $0.default == nil || args.isEmpty || !prefix.isEmpty }
        let ordered = names + leading + [amount].compactMap { $0 }
        for field in ordered {
            var offers: [Suggestion] = []
            func add(_ title: String, value: SkillValue, symbol: String, detail: String) {
                guard !title.isEmpty, title.lowercased().hasPrefix(prefix), !offers.contains(where: { $0.title == title }) else { return }
                let next = base.isEmpty ? title : base + " " + title
                guard let read = self.match(next), read.arguments[field.name] == value,
                      args.allSatisfy({ read.arguments[$0.key] == $0.value }) else { return }
                let isName = field.type == .string || field.type == .choice
                let isDefault = !isName && field.remember != true && field.default?.text == value.text
                offers.append(Suggestion(title: title, detail: isDefault ? "Default" : detail, symbol: symbol,
                                         isDefault: isDefault, isName: isName, request: next))
            }
            if field.type == .choice || field.type == .string {
                for item in options where item.field == field.name {
                    add(item.title, value: item.value, symbol: field.type == .choice ? "list.bullet" : "waveform", detail: field.displayLabel)
                    if offers.count >= limit { break }
                }
            } else {
                let days = field.type != .duration && FieldSense.unitWord(field.name) == "day"
                var amounts = field.suggestions ?? []
                if days && amounts.isEmpty { amounts = [.integer(7), .integer(30), .integer(90)] }
                if let last = lastRun[field.name] { amounts.insert(last, at: days ? amounts.count : 0) }
                if let value = field.default { amounts.append(value) }
                for candidate in amounts {
                    guard case .success(let value) = field.check(candidate), let number = Double(value.text),
                          number >= 0, number < 1e12, number > 0 || field.suggestions?.contains(candidate) == true else { continue }
                    add(manifest.amountText(number, for: field), value: value, symbol: "timer",
                        detail: days ? "Period" : field.displayLabel)
                    if offers.count >= limit { break }
                }
            }
            if !offers.isEmpty { return offers }
        }
        return []
    }

    /// Step a known name like a choice, or let the field step the amount on
    /// its own. Re-read the full request before accepting the replacement.
    public func step(_ request: String, span: InlineSpan, by delta: Int) -> (request: String, span: InlineSpan)? {
        guard let range = Range(NSRange(location: span.location, length: span.length), in: request),
              let before = match(request)?.arguments else { return nil }
        let picks = options.filter { $0.field == span.parameter }
        let replacement: String
        if let index = picks.firstIndex(where: { $0.value == before[span.parameter] }) {
            replacement = picks[((index + delta) % picks.count + picks.count) % picks.count].title
        } else {
            let local = InlineSpan(parameter: span.parameter, location: 0, length: span.length)
            guard let moved = manifest.step(String(request[range]), local, by: delta, topicRequired: false) else { return nil }
            replacement = moved.request
        }
        let changed = request.replacingCharacters(in: range, with: replacement)
        guard let after = match(changed), let place = after.spans.first(where: { $0.parameter == span.parameter }),
              after.arguments[span.parameter] != before[span.parameter],
              before.allSatisfy({ $0.key == span.parameter || after.arguments[$0.key] == $0.value }) else { return nil }
        return (changed, place)
    }
}

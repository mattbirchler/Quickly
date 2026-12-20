import Foundation

/// A value a skill parameter can hold: what JSON calls a scalar.
public enum SkillValue: Codable, Equatable, Sendable {
    case string(String)
    case integer(Int)
    case number(Double)
    case boolean(Bool)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .boolean(value)
        } else if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .boolean(let value): try container.encode(value)
        }
    }

    /// How the value reads in an environment variable or a text field.
    public var text: String {
        switch self {
        case .string(let value): value
        case .integer(let value): String(value)
        case .number(let value): value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
        case .boolean(let value): value ? "true" : "false"
        }
    }
}

public enum SkillRisk: String, Codable, Sendable, Comparable {
    case low, medium, high

    private var order: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        }
    }

    public static func < (a: SkillRisk, b: SkillRisk) -> Bool { a.order < b.order }
}

/// One thing a skill can be told: "minutes", "action".
public struct SkillParameter: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case string, integer, number, boolean, duration, file, folder, app
        case choice = "enum"
    }

    /// Lowercase letters, digits and underscores. It becomes `ARG_<NAME>`.
    public var name: String
    public var type: Kind
    public var label: String?
    public var `default`: SkillValue?
    public var required: Bool?
    /// The allowed values of an enum.
    public var values: [String]?
    /// How an enum value reads in a sentence: "shutdown" as "Shut down".
    public var labels: [String: String]?
    /// Short option titles for the review card. The summary always uses labels.
    public var controlLabels: [String: String]?
    public var control: SkillControl?
    public var symbols: [String: String]?
    public var suggestions: [SkillValue]?
    public var visibleWhen: SkillCondition?
    public var advanced: Bool?
    public var remember: Bool?
    public var context: SkillContext?
    public var previewName: String?
    /// Limits for numbers. For a duration, in seconds.
    public var min: Double?
    public var max: Double?

    public init(name: String, type: Kind, label: String? = nil, default: SkillValue? = nil, required: Bool? = nil,
                values: [String]? = nil, labels: [String: String]? = nil, controlLabels: [String: String]? = nil,
                min: Double? = nil, max: Double? = nil) {
        self.name = name
        self.type = type
        self.label = label
        self.default = `default`
        self.required = required
        self.values = values
        self.labels = labels
        self.controlLabels = controlLabels
        self.min = min
        self.max = max
    }

    public var displayLabel: String {
        label ?? name.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Older manifests use sentence fragments for both the summary and the
    /// picker. Drop only redundant wording that exactly matches the field and
    /// its values. Never drop a qualifier or guess from an opaque argument.
    public func controlTitle(for value: String) -> String {
        let full = labels?[value] ?? value
        let options = values ?? []
        func title(_ key: String) -> String {
            if let short = controlLabels?[key]?.split(whereSeparator: \.isWhitespace).joined(separator: " "),
               !short.isEmpty { return short }
            let label = labels?[key] ?? key
            let field = displayLabel.lowercased()
            let phrase = label.lowercased()
            let word = key.lowercased()
            guard !word.isEmpty, word.allSatisfy(\.isLetter) else { return label }
            if ["switch to", "set to", "use"].contains(where: { phrase == "\($0) \(word) \(field)" }) {
                return word.capitalized
            }
            if word == "toggle", options.count == 3 {
                let other = options.filter { $0 != key }.map { $0.lowercased() }
                if other.count == 2, [other, Array(other.reversed())].contains(where: {
                    phrase == "toggle \($0[0]) and \($0[1]) \(field)"
                }) { return "Toggle" }
            }
            return label
        }
        let titles = options.map { title($0).lowercased() }
        guard Set(titles).count == options.count else { return full }
        return title(value)
    }

    /// Turns a value from Claude, the router or a text field into this
    /// parameter's type, or says why it can't be.
    public func check(_ value: SkillValue) -> Result<SkillValue, ArgumentProblem> {
        func fail(_ message: String) -> Result<SkillValue, ArgumentProblem> {
            .failure(ArgumentProblem(parameter: name, message: message))
        }
        func inRange(_ number: Double, unit: String = "") -> String? {
            if let min, number < min { return "must be at least \(SkillValue.number(min).text)\(unit)" }
            if let max, number > max { return "must be at most \(SkillValue.number(max).text)\(unit)" }
            return nil
        }
        let text = value.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case .integer:
            let whole: Int?
            switch value {
            case .integer(let number): whole = number
            case .number(let number): whole = number == number.rounded() && abs(number) < 1e15 ? Int(number) : nil
            case .string: whole = Int(text)
            case .boolean: whole = nil
            }
            guard let whole else { return fail("must be a whole number") }
            if let problem = inRange(Double(whole)) { return fail(problem) }
            return .success(.integer(whole))
        case .number:
            let number: Double?
            switch value {
            case .integer(let whole): number = Double(whole)
            case .number(let double): number = double
            case .string: number = Double(text)
            case .boolean: number = nil
            }
            guard let number, number.isFinite else { return fail("must be a number") }
            if let problem = inRange(number) { return fail(problem) }
            return .success(.number(number))
        case .boolean:
            if case .boolean = value { return .success(value) }
            switch text.lowercased() {
            case "true", "yes", "on", "1": return .success(.boolean(true))
            case "false", "no", "off", "0": return .success(.boolean(false))
            default: return fail("must be yes or no")
            }
        case .choice:
            let allowed = values ?? []
            guard case .string = value, let match = allowed.first(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) else {
                return fail("must be one of: " + allowed.joined(separator: ", "))
            }
            return .success(.string(match))
        case .duration:
            let seconds: Int?
            switch value {
            case .integer(let whole): seconds = whole
            case .number(let double): seconds = double.isFinite && abs(double) < 1e12 ? Int(double.rounded()) : nil
            case .string: seconds = DurationParser.seconds(from: text)
            case .boolean: seconds = nil
            }
            guard let seconds, seconds >= 0 else { return fail("must be a length of time, such as 40 minutes") }
            if let problem = inRange(Double(seconds), unit: " seconds") { return fail(problem) }
            return .success(.integer(seconds))
        case .string:
            if case .boolean = value { return fail("must be text") }
            if let problem = stringProblem(value.text) { return fail(problem) }
            guard value.text.utf8.count <= (control == .files || control == .multiple ? 32_768 : 10_000) else { return fail("is too long") }
            guard !text.unicodeScalars.contains(where: { $0.value == 0 }) else { return fail("has a character that can't be used") }
            return .success(.string(value.text))
        case .file, .folder:
            guard case .string = value, !text.isEmpty else { return fail("must be a path") }
            let path = URL(fileURLWithPath: (text as NSString).expandingTildeInPath).standardizedFileURL.path
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return fail("isn't there: \(path)") }
            guard isFolder.boolValue == (type == .folder) else { return fail(type == .folder ? "must be a folder" : "must be a file") }
            return .success(.string(path))
        case .app:
            // A bundle identifier: letters, digits, dots and hyphens.
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
            guard case .string = value, !text.isEmpty, text.contains("."), text.unicodeScalars.allSatisfy(allowed.contains) else {
                return fail("must be an app's bundle identifier")
            }
            return .success(.string(text))
        }
    }

    /// Unlike the script, a duration field needs units. Keep the raw value
    /// for enum and boolean controls so a label never replaces a selection.
    public func inputText(for value: SkillValue) -> String {
        if type == .duration, case .success(let seconds) = check(value) { return describe(seconds) }
        return value.text
    }

    /// The value as words for a summary: "Shut down", "40", "1 hour 30 minutes".
    public func describe(_ value: SkillValue) -> String {
        switch type {
        case .choice: labels?[value.text] ?? value.text
        case .string where control == .files:
            Self.list(value.text)?.count == 1 ? "1 file" : "\(Self.list(value.text)?.count ?? 0) files"
        case .string where control == .multiple: (Self.list(value.text) ?? []).map { labels?[$0] ?? $0 }.joined(separator: ", ")
        case .duration: DurationParser.words(for: Int(value.text) ?? 0)
        case .boolean: value == .boolean(true) ? "yes" : "no"
        default: value.text
        }
    }
}

public struct ArgumentProblem: Error, Equatable, Sendable {
    public let parameter: String
    public let message: String

    public init(parameter: String, message: String) {
        self.parameter = parameter
        self.message = message
    }
}

/// `skill.json`: everything about a skill except its script.
public struct SkillManifest: Codable, Equatable, Sendable {
    public enum Runner: String, Codable, Sendable {
        case zsh, applescript
        /// A small floating panel drawn with HTML. The entry is its page.
        case panel
    }

    /// How a panel skill's window starts out.
    public struct Panel: Codable, Equatable, Sendable {
        public enum Position: String, Codable, Sendable {
            case topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right"
            case center, nearCursor = "near-cursor"
        }

        public var width: Double?
        public var height: Double?
        public var position: Position?
        /// True when the page draws on a clear background.
        public var transparent: Bool?

        public init(width: Double? = nil, height: Double? = nil, position: Position? = nil, transparent: Bool? = nil) {
            self.width = width
            self.height = height
            self.position = position
            self.transparent = transparent
        }
    }

    public struct LongRunning: Codable, Equatable, Sendable {
        /// The parameter that says how long the skill waits before acting,
        /// for the menu bar countdown.
        public var countdownFrom: String?

        public init(countdownFrom: String? = nil) {
            self.countdownFrom = countdownFrom
        }
    }

    public struct Origin: Codable, Equatable, Sendable {
        public var createdBy: String
        public var jobId: String?
        public var createdAt: String?

        public init(createdBy: String, jobId: String? = nil, createdAt: String? = nil) {
            self.createdBy = createdBy
            self.jobId = jobId
            self.createdAt = createdAt
        }
    }

    public static let currentSchema = 1
    public static let currentContract = 1

    public var schemaVersion: Int
    /// The input and output contract the script was written for.
    public var contract: Int?
    public var id: String
    public var version: Int
    public var title: String
    public var description: String
    public var runner: Runner
    public var entry: String
    public var parameters: [SkillParameter]
    /// "{action} this Mac in {minutes} minutes".
    public var summaryTemplate: String
    /// Requests that should lead to this skill.
    public var examples: [String]
    public var longRunning: LongRunning?
    public var timeoutSeconds: Int?
    public var risk: SkillRisk
    /// macOS permissions a run will likely ask for, such as "Automation: System Events".
    public var permissions: [String]
    public var needsAdmin: Bool
    public var origin: Origin?
    /// Only for a panel skill.
    public var panel: Panel?
    /// Domains a panel's page may reach. Empty or missing means no network.
    public var network: [String]?
    public var requests: [SkillAPI]?
    public var connected: Bool { requests?.isEmpty == false }

    public var isPanel: Bool { runner == .panel }

    public init(id: String, version: Int = 1, title: String, description: String, runner: Runner = .zsh, entry: String = "run.zsh",
                parameters: [SkillParameter] = [], summaryTemplate: String, examples: [String] = [], longRunning: LongRunning? = nil,
                timeoutSeconds: Int? = nil, risk: SkillRisk = .low, permissions: [String] = [], needsAdmin: Bool = false,
                origin: Origin? = nil) {
        schemaVersion = Self.currentSchema
        contract = Self.currentContract
        self.id = id
        self.version = version
        self.title = title
        self.description = description
        self.runner = runner
        self.entry = entry
        self.parameters = parameters
        self.summaryTemplate = summaryTemplate
        self.examples = examples
        self.longRunning = longRunning
        self.timeoutSeconds = timeoutSeconds
        self.risk = risk
        self.permissions = permissions
        self.needsAdmin = needsAdmin
        self.origin = origin
    }

    public func parameter(named name: String) -> SkillParameter? {
        parameters.first { $0.name == name }
    }

    // MARK: Checking the manifest itself

    private static func isName(_ text: String, extra: String) -> Bool {
        guard let first = text.unicodeScalars.first, text.utf8.count <= 64 else { return false }
        let letters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz")
        let rest = letters.union(CharacterSet(charactersIn: "0123456789" + extra))
        return (letters.contains(first) || ("0"..."9").contains(Character(first)) && extra == "-")
            && text.unicodeScalars.allSatisfy(rest.contains)
    }

    /// What's wrong with the manifest, in plain words. Empty when it's fine.
    ///
    /// The id becomes a folder name and parameter names become environment
    /// variables, so both are held to a few safe characters.
    public func problems() -> [String] {
        var found: [String] = []
        if schemaVersion != Self.currentSchema { found.append("schemaVersion \(schemaVersion) isn't one this version of Quickly reads.") }
        if let contract, contract != Self.currentContract { found.append("Contract \(contract) isn't one this version of Quickly runs.") }
        if !Self.isName(id, extra: "-") { found.append("The id must be lowercase letters, digits and hyphens.") }
        if version < 1 { found.append("The version must be 1 or more.") }
        if title.trimmingCharacters(in: .whitespaces).isEmpty { found.append("The title is empty.") }
        if entry.isEmpty || entry.contains("/") || entry.hasPrefix(".") || entry == "skill.json" {
            found.append("The entry must be the name of a file in the skill's folder.")
        }
        if runner == .panel {
            if !entry.hasSuffix(".html") { found.append("A panel skill's entry must be an HTML file.") }
            if let width = panel?.width, !(80...1200).contains(width) { found.append("The panel's width must be between 80 and 1200.") }
            if let height = panel?.height, !(40...900).contains(height) { found.append("The panel's height must be between 40 and 900.") }
        }
        if let requests, !requests.isEmpty {
            if !isPanel || network?.isEmpty == false {
                found.append("Connected skills must be panels without direct network access.")
            }
            if requests.count > 24 || Set(requests.map(\.name)).count != requests.count || !requests.allSatisfy(\.valid) {
                found.append("Declare at most 24 unique API request names with valid connection names and relative paths.")
            }
        }
        for domain in network ?? [] where domain.range(of: #"^([a-z0-9-]+\.)+[a-z]{2,}$"#, options: .regularExpression) == nil {
            found.append("“\(domain)” in network isn't a plain domain name such as api.example.com.")
        }
        if let timeoutSeconds, !(1...86_400 * 7).contains(timeoutSeconds) { found.append("timeoutSeconds must be between 1 second and a week.") }
        var seen = Set<String>()
        for parameter in parameters {
            let name = parameter.name
            if !Self.isName(name, extra: "_") || name.first?.isNumber == true {
                found.append("Parameter “\(name)”: names must be lowercase letters, digits and underscores.")
            }
            if !seen.insert(name).inserted { found.append("Parameter “\(name)” is there twice.") }
            if let issue = parameter.controlProblem(in: self) { found.append("Parameter “\(name)” " + issue + ".") }
            if parameter.type == .choice, (parameter.values ?? []).isEmpty { found.append("Parameter “\(name)” is an enum with no values.") }
            if let min = parameter.min, let max = parameter.max, min > max { found.append("Parameter “\(name)” has a minimum above its maximum.") }
            if let value = parameter.default, parameter.type != .file, parameter.type != .folder,
               case .failure(let problem) = parameter.check(value) {
                found.append("Parameter “\(name)”: the default \(problem.message).")
            }
        }
        for name in Self.placeholders(in: summaryTemplate) where parameter(named: name) == nil {
            found.append("The summary mentions {\(name)}, which isn't a parameter.")
        }
        if let from = longRunning?.countdownFrom {
            if let parameter = parameter(named: from) {
                if ![.integer, .number, .duration].contains(parameter.type) { found.append("The countdown parameter “\(from)” must be a number or a duration.") }
            } else {
                found.append("The countdown comes from “\(from)”, which isn't a parameter.")
            }
        }
        return found
    }

    private static func placeholders(in template: String) -> [String] {
        var names: [String] = []
        var rest = template[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            names.append(String(rest[rest.index(after: open)..<close]))
            rest = rest[rest.index(after: close)...]
        }
        return names
    }

    // MARK: Arguments

    /// Checks arguments against the parameters and fills in defaults.
    /// Nothing reaches a script without passing through here.
    public func validate(_ raw: [String: SkillValue]) -> Result<[String: SkillValue], ArgumentProblems> {
        var checked: [String: SkillValue] = [:]
        var problems: [ArgumentProblem] = []
        for name in raw.keys.sorted() where parameter(named: name) == nil {
            problems.append(ArgumentProblem(parameter: name, message: "isn't something this skill takes"))
        }
        for parameter in parameters {
            guard isVisible(parameter, in: raw) else { continue }
            let given = raw[parameter.name].flatMap { value -> SkillValue? in
                // An empty text field means "not given".
                if case .string(let text) = value, text.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
                return value
            }
            guard let value = given ?? parameter.default else {
                if parameter.required == true { problems.append(ArgumentProblem(parameter: parameter.name, message: "is needed")) }
                continue
            }
            switch parameter.check(value) {
            case .success(let typed): checked[parameter.name] = typed
            case .failure(let problem): problems.append(problem)
            }
        }
        return problems.isEmpty ? .success(checked) : .failure(ArgumentProblems(problems))
    }

    /// The sentence for this run: "Shut down this Mac in 40 minutes".
    public func summary(for arguments: [String: SkillValue]) -> String {
        var text = summaryTemplate
        for parameter in parameters {
            let value = isVisible(parameter, in: arguments) ? arguments[parameter.name] ?? parameter.default : nil
            text = text.replacingOccurrences(of: "{\(parameter.name)}", with: value.map(parameter.describe) ?? "…")
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? title : text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Seconds until a long-running skill acts, from its countdown parameter.
    /// A plain number there is taken as minutes, the way people say it.
    public func countdownSeconds(for arguments: [String: SkillValue]) -> Int? {
        guard let name = longRunning?.countdownFrom, let parameter = parameter(named: name),
              let value = arguments[name], let number = Double(value.text) else { return nil }
        if parameter.type == .duration { return Int(number) }
        return name.lowercased().contains("second") ? Int(number) : name.lowercased().contains("hour") ? Int(number * 3600) : Int(number * 60)
    }

    /// The arguments as a script gets them. Values go in as environment
    /// variables, never as script text, so `10; rm -rf ~` stays a value.
    public func environment(for arguments: [String: SkillValue]) -> [String: String] {
        var environment: [String: String] = [:]
        for (name, value) in arguments { environment["ARG_" + name.uppercased()] = value.text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        environment["QUICKLY_ARGS"] = (try? encoder.encode(arguments)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        environment["QUICKLY_CONTRACT"] = String(Self.currentContract)
        return environment
    }

    /// For AppleScript: the arguments as text, in the order the parameters are declared.
    public func argumentList(for arguments: [String: SkillValue]) -> [String] {
        parameters.map { arguments[$0.name]?.text ?? "" }
    }
}

public struct ArgumentProblems: Error, Equatable, Sendable {
    public let problems: [ArgumentProblem]

    public init(_ problems: [ArgumentProblem]) {
        self.problems = problems
    }

    public func message(for manifest: SkillManifest) -> String {
        problems.map { problem in
            (manifest.parameter(named: problem.parameter)?.displayLabel ?? problem.parameter) + " " + problem.message
        }.joined(separator: ". ") + "."
    }
}

/// Reads lengths of time the way people write them, into seconds.
public enum DurationParser {
    private static let units: [(names: [String], seconds: Double)] = [
        (["s", "sec", "secs", "second", "seconds"], 1),
        (["m", "min", "mins", "minute", "minutes"], 60),
        (["h", "hr", "hrs", "hour", "hours"], 3600),
        (["d", "day", "days"], 86_400),
        (["w", "wk", "week", "weeks"], 604_800),
    ]

    /// "40 minutes", "1h30m", "90s", "1:30", "an hour and a half", "half an hour".
    /// A bare number has no unit and isn't a duration.
    public static func seconds(from text: String) -> Int? {
        var lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !lower.isEmpty else { return nil }
        // "an hour and a half": half of the last unit named, added at the end.
        let andHalf = lower.contains("and a half")
        lower = lower.replacingOccurrences(of: "and a half", with: " ")
        // 1:30 is an hour and a half; 1:30:00 too.
        let clock = lower.split(separator: ":")
        if clock.count == 2 || clock.count == 3, clock.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
            let parts = clock.compactMap { Double($0) }
            let seconds = parts[0] * 3600 + parts[1] * 60 + (parts.count == 3 ? parts[2] : 0)
            return Int(seconds)
        }
        // Split "1h30m" into "1 h 30 m", then read number and unit pairs.
        var spaced = ""
        var previous: Character = " "
        for character in lower {
            let isDigit = character.isNumber || character == "."
            let wasDigit = previous.isNumber || previous == "."
            if character != " ", previous != " ", isDigit != wasDigit, character != "-", previous != "-" { spaced.append(" ") }
            spaced.append(character)
            previous = character
        }
        let tokens = spaced.split { $0 == " " || $0 == "," }.map(String.init).filter { !["and", "of", "in", "for"].contains($0) }
        var total = 0.0
        var amount: Double?
        var lastUnit: Double?
        var matchedUnit = false
        for token in tokens {
            if token == "a" || token == "an" {
                // "an hour" is one hour; in "half an hour" the "an" adds nothing.
                if amount == nil { amount = 1 }
            } else if let number = Double(token) ?? NumberWords.value(of: token) {
                if token == "half" {
                    amount = (amount ?? 0) + 0.5
                } else if let tens = amount, tens >= 20, tens.truncatingRemainder(dividingBy: 10) == 0, number < 10, Double(token) == nil {
                    // "forty five".
                    amount = tens + number
                } else {
                    amount = number
                }
            } else if let unit = units.first(where: { $0.names.contains(token) })?.seconds {
                total += (amount ?? 1) * unit
                amount = nil
                lastUnit = unit
                matchedUnit = true
            } else {
                return nil
            }
        }
        if andHalf { total += (lastUnit ?? 0) / 2 }
        guard matchedUnit, amount == nil, total.isFinite, total >= 0, total < 1e10 else { return nil }
        return Int(total.rounded())
    }

    /// 5400 as "1 hour 30 minutes".
    public static func words(for seconds: Int) -> String {
        guard seconds > 0 else { return "0 seconds" }
        var rest = seconds
        var parts: [String] = []
        for (unit, name) in [(86_400, "day"), (3600, "hour"), (60, "minute"), (1, "second")] {
            let count = rest / unit
            rest %= unit
            if count > 0 { parts.append("\(count) \(name)\(count == 1 ? "" : "s")") }
        }
        return parts.joined(separator: " ")
    }
}

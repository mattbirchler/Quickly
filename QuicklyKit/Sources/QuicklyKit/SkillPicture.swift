import Foundation

/// The picture on a skill's Home card. What the skill asks for decides it,
/// and it's filled in with what the skill would use right now.
public enum SkillPicture: Equatable, Sendable {
    /// A length of time. `filled` is how much of the face is covered: the
    /// minutes out of an hour, or what's left of a countdown.
    case dial(filled: Double)
    /// A number with limits.
    case levels(filled: Int, of: Int)
    /// One of a few choices.
    case choices(count: Int, selected: Int?)
    case toggle(on: Bool)
    /// Some words, a file or an app.
    case words
    /// Nothing to ask: it just goes.
    case button
    /// A panel that opens with nothing to ask.
    case window

    public static let levelCount = 10
    public static let mostChoices = 5
    private static let seconds = ["seconds": 1.0, "secs": 1, "minutes": 60, "mins": 60, "hours": 3600, "delay": 60, "duration": 60]

    /// - Parameters:
    ///   - countdown: for a run that's waiting, from 1 at the start to 0 when it acts.
    ///   - isDark: the Mac's appearance, for a skill that chooses between dark and light.
    public init(manifest: SkillManifest, countdown: Double? = nil, isDark: Bool? = nil) {
        if let countdown {
            self = .dial(filled: Swift.min(1, Swift.max(0, countdown)))
            return
        }
        // Hidden and advanced inputs aren't what the skill is about.
        let asked = manifest.parameters.filter { $0.advanced != true && $0.visibleWhen == nil }
        func number(_ parameter: SkillParameter) -> Double? { parameter.default.flatMap { Double($0.text) } }
        func unit(_ parameter: SkillParameter) -> Double? {
            if parameter.type == .duration { return 1 }
            guard parameter.type == .integer || parameter.type == .number else { return nil }
            return Self.seconds[parameter.name]
        }
        if let time = asked.first(where: { unit($0) != nil }), let unit = unit(time) {
            self = .dial(filled: Swift.min(1, Swift.max(0, (number(time) ?? 0) * unit / 3600)))
            return
        }
        // Otherwise the first thing it asks for is what it's about.
        guard let first = asked.first else {
            self = manifest.isPanel ? .window : .button
            return
        }
        if first.type == .integer || first.type == .number, let low = first.min, let high = first.max, high > low {
            let limited = first
            let part = ((number(limited) ?? low) - low) / (high - low)
            self = .levels(filled: Int((Swift.min(1, Swift.max(0, part)) * Double(Self.levelCount)).rounded()), of: Self.levelCount)
        } else if first.type == .choice, let values = first.values, values.count > 1 {
            let choice = first
            var current = choice.default?.text
            if let isDark, values.contains("dark"), values.contains("light") { current = isDark ? "dark" : "light" }
            let index = current.flatMap { values.firstIndex(of: $0) }
            self = .choices(count: Swift.min(values.count, Self.mostChoices), selected: index.flatMap { $0 < Self.mostChoices ? $0 : nil })
        } else if first.type == .boolean {
            self = .toggle(on: first.default == .boolean(true))
        } else {
            self = .words
        }
    }

    /// For VoiceOver and the tooltip.
    public var description: String {
        switch self {
        case .dial: "Takes a length of time"
        case .levels: "Takes a number"
        case .choices(let count, _): "Chooses one of \(count)"
        case .toggle(let on): on ? "On" : "Off"
        case .words: "Takes some words"
        case .button: "Runs right away"
        case .window: "Opens a panel"
        }
    }
}

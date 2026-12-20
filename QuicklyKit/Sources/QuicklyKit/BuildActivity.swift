import Foundation

/// Activity shows public assistant messages and descriptions of operations.
/// Tool payloads, private reasoning and raw transcript records stay out of it.
public struct BuildStep: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case phase, tool, message, warning }
    public let time: Date
    public let kind: Kind
    public let text: String

    public init(_ kind: Kind, _ text: String, at time: Date = Date()) {
        self.kind = kind
        self.text = String(text.prefix(1200))
        self.time = time
    }

    public init(event: BuildEvent, at time: Date = Date()) {
        switch event {
        case .started: self.init(.phase, "Claude Code started", at: time)
        case .progress(let text): self.init(.tool, text, at: time)
        case .message(let text): self.init(.message, text, at: time)
        case .denied(let denial): self.init(.warning, "Permission denied for " + denial.tool, at: time)
        case .wrote(let name): self.init(.tool, "Saved " + name, at: time)
        }
    }

    /// Older builds have the original JSONL transcript but no timeline in
    /// job.json. Replay the same public events off the main thread on demand.
    public static func replay(_ data: Data, created: Date) -> [BuildStep] {
        var stream = BuildStream()
        var steps = [BuildStep]()
        var time = created
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        for line in data.split(separator: 10) {
            if Task.isCancelled { break }
            let events = stream.consume(String(decoding: line, as: UTF8.self))
            guard !events.isEmpty else { continue }
            if let timestamp = stream.timestamp {
                time = (try? fractional.parse(timestamp)) ?? (try? Date.ISO8601FormatStyle().parse(timestamp)) ?? time
            }
            steps += events.map { BuildStep(event: $0, at: time) }
        }
        return Array(steps.suffix(150))
    }
}

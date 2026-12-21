/// What the logo says about Quickly. The ring is the app and the pointer is
/// the user: the ring shows the work going on, and the pointer steps aside
/// while there is any, then comes back when something needs a person.
public struct StatusLight: Equatable, Sendable {
    public enum Ring: Equatable, Sendable {
        case ready
        /// Claude is working. Nobody knows for how long, so this never
        /// claims to be partway through.
        case building
        /// A skill will act when this reaches zero, from 1.
        case counting(left: Double)
        case listening
        /// A build or a skill failed and nobody has looked yet.
        case broken
    }

    public let ring: Ring
    public let needsYou: Bool

    /// There is one ring, so it shows the most pressing thing. The pointer
    /// is separate, and can ask for attention during any of them.
    public init(listening: Bool = false, broken: Bool = false, countdown: Double? = nil, building: Bool = false, waiting: Bool = false) {
        if listening {
            ring = .listening
        } else if broken {
            ring = .broken
        } else if let countdown {
            // Sixtieths are finer than a menu bar icon can show, and
            // rounding saves redrawing one that would look the same.
            ring = .counting(left: (min(1, max(0, countdown)) * 60).rounded(.up) / 60)
        } else if building {
            ring = .building
        } else {
            ring = .ready
        }
        needsYou = waiting || broken
    }

    public var showsPointer: Bool { ring == .ready || needsYou }

    public var label: String {
        let doing: String? = switch ring {
        case .ready: nil
        case .building: "building a skill"
        case .counting: "counting down"
        case .listening: "listening"
        case .broken: "something didn’t work"
        }
        let parts = [doing, needsYou && ring != .broken ? "waiting for you" : nil].compactMap { $0 }
        return parts.isEmpty ? "Quickly" : "Quickly: " + parts.joined(separator: ", ")
    }
}

/// One prompt per open. Redrawing the launcher or changing a theme never
/// advances the shuffle, and successive bags cannot repeat at the seam.
public struct LauncherPrompts {
    public static let phrases = [
        "what do you need?", "find something", "looking for…", "search", "get this done",
        "what’s next?", "open something", "where to?", "what’s on your mind?",
        "find that thing", "run a skill", "let’s get started"
    ]

    private var bag: [String] = []
    public private(set) var current = ""

    public init() {}

    public mutating func advance() {
        if bag.isEmpty {
            bag = Self.phrases.shuffled()
            if bag.last == current { bag.swapAt(0, bag.count - 1) }
        }
        current = bag.removeLast()
    }
}

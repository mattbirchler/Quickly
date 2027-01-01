import Foundation

/// One open window of another app, as the launcher lists it.
public struct OpenWindow: Equatable, Identifiable, Sendable {
    /// Its place in this reading of the windows. Good until the next one.
    public var id: Int
    public var app: String
    public var title: String
    public var isMinimized: Bool

    public init(id: Int, app: String, title: String, isMinimized: Bool = false) {
        self.id = id
        self.app = app
        self.title = title
        self.isMinimized = isMinimized
    }

    /// What's typed to get the list, and the words after it to narrow it down.
    /// "windows", "windows invoice", "switch window safari".
    public static func query(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        for lead in [["switch", "to", "window"], ["switch", "windows"], ["switch", "window"], ["windows"]]
        where words.count >= lead.count && Array(words.prefix(lead.count)) == lead {
            return text.split(whereSeparator: \.isWhitespace).dropFirst(lead.count).joined(separator: " ")
        }
        return nil
    }

    /// Every word has to be in the window's title or its app's name. The order they were read in is kept.
    public static func search(_ text: String, in windows: [OpenWindow], limit: Int) -> [OpenWindow] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return Array(windows.prefix(limit)) }
        var found: [OpenWindow] = []
        for window in windows where words.allSatisfy({ window.title.localizedStandardContains($0) || window.app.localizedStandardContains($0) }) {
            found.append(window)
            if found.count == limit { break }
        }
        return found
    }
}

/// A quickly:// link. Links only show something: the launcher with words
/// typed in, or one of Quickly's windows. Nothing runs until a person presses
/// Return, since any web page can open a link.
public enum QuicklyLink: Equatable, Sendable {
    case launcher(String)
    case emoji
    case clipboard
    case windows(String)
    case settings
    case skills
    case usage

    public static let scheme = "quickly"
    /// Longer than anyone would type. A link that carries more is cut here.
    public static let longestText = 300

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // "quickly://search?q=x" and "quickly:search?q=x" both work.
        let name = (parts.host ?? parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let typed = parts.queryItems?.first { ["q", "query", "text"].contains($0.name.lowercased()) }?.value ?? ""
        let text = String(typed.filter { !$0.isNewline && $0 != "\0" }.prefix(Self.longestText)).trimmingCharacters(in: .whitespaces)
        switch name {
        case "", "open", "show", "search", "launcher": self = .launcher(text)
        case "emoji": self = .emoji
        case "clipboard", "clips": self = .clipboard
        case "windows": self = .windows(text)
        case "settings", "preferences": self = .settings
        case "skills": self = .skills
        case "usage": self = .usage
        default: return nil
        }
    }

    /// The link that opens the launcher with this typed in.
    public static func search(_ text: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "search"
        parts.queryItems = [URLQueryItem(name: "q", value: text)]
        return parts.url
    }
}

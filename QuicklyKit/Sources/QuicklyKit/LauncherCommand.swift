import Foundation

/// These commands affect Quickly itself. Longer sentences such as
/// “restart my Mac in an hour” belong to the normal skill router.
public enum LauncherCommand: String, CaseIterable, Sendable {
    case quit = "Quit Quickly"
    case restart = "Restart Quickly"

    public init?(query: String) {
        let phrase = query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        switch phrase {
        case "quit", "quit quickly": self = .quit
        case "restart", "restart quickly", "relaunch", "relaunch quickly": self = .restart
        default: return nil
        }
    }
}

public enum ActionFilter {
    public static func matches(_ title: String, query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { title.localizedStandardContains(String($0)) }
    }
}

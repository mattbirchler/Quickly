import Foundation

/// The user's Apple Shortcuts as launcher results. `shortcuts list` prints
/// one name per line, and `shortcuts run` takes that name.
public enum AppleShortcuts {
    public static let tool = "/usr/bin/shortcuts"
    public static let appPath = "/System/Applications/Shortcuts.app"

    /// - Parameter output: what `shortcuts list` printed.
    public static func items(from output: String) -> [SearchItem] {
        var seen = Set<String>()
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            let name = line.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.count <= 200, seen.insert(name).inserted,
                  let url = openURL(name) else { return nil }
            return SearchItem(id: "shortcut:" + name, kind: .shortcut, title: name, url: url, iconPath: appPath)
        }
    }

    /// Opens the shortcut in the Shortcuts app, for editing.
    public static func openURL(_ name: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "shortcuts"
        parts.host = "open-shortcut"
        parts.queryItems = [URLQueryItem(name: "name", value: name)]
        return parts.url
    }
}

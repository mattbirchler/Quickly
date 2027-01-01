import Foundation

/// The folders a person opens by name: "downloads", "documents", "icloud drive".
public enum CommonFolders {
    private static let known: [(title: String, path: String, keywords: [String])] = [
        ("Downloads", "~/Downloads", []),
        ("Documents", "~/Documents", ["docs"]),
        ("Desktop", "~/Desktop", []),
        ("Applications", "/Applications", ["apps folder"]),
        ("Pictures", "~/Pictures", ["photos folder", "images"]),
        ("Movies", "~/Movies", ["videos"]),
        ("Music", "~/Music", []),
        ("Home Folder", "~", ["home", "user folder"]),
        ("iCloud Drive", "~/Library/Mobile Documents/com~apple~CloudDocs", ["icloud"]),
        ("Library", "~/Library", ["user library"]),
        ("Developer", "~/Developer", []),
        ("Screenshots", "~/Pictures/Screenshots", []),
    ]

    /// The ones that exist on this Mac.
    public static func scan(home: String = NSHomeDirectory()) -> [SearchItem] {
        known.compactMap { folder in
            let path = folder.path.hasPrefix("~") ? home + folder.path.dropFirst() : folder.path
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
            return SearchItem(id: "folder:" + folder.path, kind: .folder, title: folder.title, url: URL(fileURLWithPath: path),
                              iconPath: path, aliases: folder.keywords)
        }
    }
}

/// Something typed that is an address and nothing else: "birchtree.me",
/// "https://example.com/page", "localhost:3000".
public struct WebAddress: Equatable, Sendable {
    public let url: URL
    /// Short enough for a row: no scheme, no trailing slash.
    public let display: String

    /// Endings common enough to mean a site. A longer list would claim file
    /// names like "notes.md" and "build.zip".
    private static let endings: Set<String> = [
        "com", "org", "net", "me", "io", "co", "dev", "app", "ai", "edu", "gov", "uk", "us", "ca", "de", "fr", "jp", "au", "tv", "fm",
        "xyz", "info", "blog", "social", "news", "so", "to", "gg", "ly", "in", "eu", "nl", "es", "it", "ch", "se", "no", "nz", "ie",
        "cc", "page", "site", "online", "tech", "design", "cloud", "club", "store", "shop", "wiki", "art", "be", "at", "dk", "fi", "pl",
    ]

    public init?(_ text: String) {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard typed.count >= 4, typed.count <= 2_000, !typed.contains(where: \.isWhitespace) else { return nil }
        let lower = typed.lowercased()
        let hasScheme = lower.hasPrefix("https://") || lower.hasPrefix("http://")
        let rest = hasScheme ? String(typed[typed.range(of: "://")!.upperBound...]) : typed
        let authority = rest.prefix { !"/?#".contains($0) }
        let parts = authority.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, let host = parts.first.map({ $0.lowercased() }), !host.isEmpty else { return nil }
        if parts.count == 2, !(parts[1].allSatisfy(\.isNumber) && (1...5).contains(parts[1].count)) { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }) else { return nil }
        let isLocal = host == "localhost"
        let isNumbers = labels.count == 4 && labels.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
        // With the scheme typed, any host will do. Without it, a bare IP address needs a port or path to not be a sum.
        let isSite = labels.count >= 2 && Self.endings.contains(String(labels[labels.count - 1]))
        guard hasScheme ? labels.count >= 2 || isLocal : isSite || (isLocal && rest.count > host.count) || (isNumbers && rest.count > host.count) else { return nil }
        // Sites get https. Something on this Mac or the local network usually doesn't have it.
        let scheme = isLocal || isNumbers ? "http://" : "https://"
        guard let url = URL(string: hasScheme ? typed : scheme + typed), url.host() != nil else { return nil }
        self.url = url
        var display = rest
        while display.hasSuffix("/") { display.removeLast() }
        self.display = display
    }
}

import Foundation

/// Finds installed apps by reading the folders they live in. A few hundred
/// apps take a few milliseconds, and it works with Spotlight indexing off.
public enum AppScanner {
    /// Folders searched for apps, a couple of levels deep.
    public static var appFolders: [URL] {
        [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            // Safari ships in its own system volume. Finder shows it in
            // /Applications, but listing that folder doesn't.
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications"),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
        ]
    }

    /// CoreServices holds a hundred background helpers. These are the ones
    /// a person opens by name.
    static let coreServicesApps = ["Finder.app"]

    public static func scan() -> [SearchItem] {
        scan(folders: appFolders)
    }

    static func scan(folders: [URL]) -> [SearchItem] {
        var seen = Set<String>()
        var items: [SearchItem] = []
        var xcodes: [URL] = []
        func add(_ url: URL) {
            guard let item = item(for: url) else { return }
            // Every copy shares one ID, so these are sorted out below.
            if item.bundleID == "com.apple.dt.Xcode" { return xcodes.append(url) }
            if seen.insert(item.id).inserted { items.append(item) }
        }
        for folder in folders {
            collect(in: folder, depth: 0, add: add)
        }
        for name in coreServicesApps {
            add(URL(fileURLWithPath: "/System/Library/CoreServices").appendingPathComponent(name))
        }
        // Xcode keeps Icon Composer, Instruments and others inside itself.
        // Xcode.app goes first, so it keeps the plain ID and its tools the
        // plain names. A beta's copies say which Xcode they came from.
        func name(_ xcode: URL) -> String { xcode.deletingPathExtension().lastPathComponent }
        xcodes.sort { a, b in
            if (name(a) == "Xcode") != (name(b) == "Xcode") { return name(a) == "Xcode" }
            return name(a) < name(b)
        }
        for xcode in xcodes {
            if var app = item(for: xcode) {
                // Its file name already tells it apart, so the title stays.
                if seen.contains(app.id) { app = app.copy(from: name(xcode), title: app.title) }
                if seen.insert(app.id).inserted { items.append(app) }
            }
            collect(in: xcode.appendingPathComponent("Contents/Applications"), depth: 0) { url in
                guard var tool = item(for: url) else { return }
                if seen.contains(tool.id) { tool = tool.copy(from: name(xcode), title: "\(tool.title) (\(name(xcode)))") }
                if seen.insert(tool.id).inserted { items.append(tool) }
            }
        }
        return items
    }

    private static func collect(in folder: URL, depth: Int, add: (URL) -> Void) {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return }
        for child in children {
            if child.pathExtension == "app" {
                add(child)
            } else if depth < 2, (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                collect(in: child, depth: depth + 1, add: add)
            }
        }
    }

    static func item(for url: URL) -> SearchItem? {
        let info = infoDictionary(for: url)
        if info?["LSBackgroundOnly"] as? Bool == true { return nil }
        let fileName = url.deletingPathExtension().lastPathComponent
        var title = (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? fileName
        if title.hasSuffix(".app") { title.removeLast(4) }
        let bundleID = info?["CFBundleIdentifier"] as? String

        var aliases: [String] = []
        func alias(_ candidate: String?) {
            guard let candidate, !candidate.isEmpty,
                  candidate.caseInsensitiveCompare(title) != .orderedSame,
                  !aliases.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) else { return }
            aliases.append(candidate)
        }
        alias(fileName)
        alias(info?["CFBundleDisplayName"] as? String)
        alias(info?["CFBundleName"] as? String)
        alias(acronym(of: title))
        for name in formerNames[bundleID ?? ""] ?? [] { alias(name) }

        return SearchItem(id: "app:" + (bundleID ?? url.path), kind: .app, title: title, url: url,
                          bundleID: bundleID, iconPath: url.path, aliases: aliases)
    }

    private static func infoDictionary(for url: URL) -> [String: Any]? {
        // iPhone and iPad apps on the Mac keep their Info.plist one level in.
        for path in ["Contents/Info.plist", "WrappedBundle/Info.plist", "Info.plist"] {
            if let data = try? Data(contentsOf: url.appendingPathComponent(path)),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                return plist
            }
        }
        return nil
    }

    /// What people still call an app Apple renamed.
    static let formerNames: [String: [String]] = [
        "com.apple.systempreferences": ["System Preferences", "Preferences", "Prefs"],
        "com.apple.apps.launcher": ["Launchpad"],
        "com.apple.Music": ["iTunes"],
        "com.apple.iBooksX": ["iBooks"],
    ]

    /// "Visual Studio Code" gives "vsc". Nil for one-word names.
    static func acronym(of name: String) -> String? {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
        guard words.count >= 2 else { return nil }
        let letters = words.compactMap { $0.first }.filter { $0.isLetter || $0.isNumber }
        return letters.count >= 2 ? String(letters).lowercased() : nil
    }
}

private extension SearchItem {
    /// The same app from another Xcode, with its own ID and title.
    func copy(from source: String, title: String) -> SearchItem {
        SearchItem(id: id + "@" + source, kind: kind, title: title, url: url,
                   bundleID: bundleID, iconPath: iconPath, aliases: aliases)
    }
}

import AppKit

/// A file or folder found by name.
struct FileHit: Equatable {
    let path: String
    let name: String
    /// The folder it's in, with the home folder shortened to ~.
    let place: String
}

/// Finds files and folders by name through the Spotlight index, scoped to
/// the home folder. Typing never waits on it: a search starts a moment
/// after the last keystroke and its results arrive later, on their own.
final class FileSearch {
    /// One short of a full list: the last row goes on to Spotlight.
    static let maxHits = 7
    /// True from a search starting until its results are in.
    private(set) var isSearching = false
    private static let noise = ["/build/", "/Build/", "/DerivedData/", "/node_modules/", "/.build/", "/Pods/", "/.git/", "/dist/", "/.next/", "/target/"]
    private let query = NSMetadataQuery()
    private var pending: DispatchWorkItem?
    private(set) var text = ""
    private(set) var hits: [FileHit] = []
    /// Called on the main thread when results for `text` are in.
    var onResults: (() -> Void)?

    init() {
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.notificationBatchingInterval = 0.05
        // Most recently used first, so the file you had open yesterday beats one from years ago.
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(gathered), name: .NSMetadataQueryDidFinishGathering, object: query)
        center.addObserver(self, selector: #selector(progressed), name: .NSMetadataQueryGatheringProgress, object: query)
    }

    /// Hits for exactly this text, if they're in.
    func hits(for text: String) -> [FileHit] {
        text == self.text ? hits : []
    }

    func search(_ text: String) {
        guard text != self.text else { return }
        pending?.cancel()
        query.stop()
        self.text = text
        hits = []
        isSearching = text.count >= 3
        // Too short to mean a file: one letter matches half the disk.
        guard text.count >= 3 else { return }
        let work = DispatchWorkItem { [weak self] in self?.start(text) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func stop() {
        pending?.cancel()
        query.stop()
        text = ""
        hits = []
        isSearching = false
    }

    private func start(_ text: String) {
        let words = text.split(separator: " ").map(String.init)
        // The Spotlight index matches names with LIKE and wildcards. Wildcards in what was typed are taken out.
        let parts = words.map { word in
            NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey,
                        "*" + word.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "?", with: "").replacingOccurrences(of: "\\", with: "") + "*")
        }
        query.predicate = parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
        query.enableUpdates()
        query.start()
    }

    @objc private func progressed() {
        // Enough to fill the rows: no need to wait for the whole disk.
        if query.resultCount >= 150 { finish() }
    }

    @objc private func gathered() {
        finish()
    }

    private func finish() {
        guard query.isStarted, !query.isStopped else { return }
        query.disableUpdates()
        let wanted = text.lowercased()
        var found: [(hit: FileHit, rank: Int, order: Int)] = []
        let home = NSHomeDirectory()
        for index in 0..<min(query.resultCount, 200) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            // Not the insides of the Library, which Spotlight sometimes returns for names like "cache".
            // Apps have their own rows.
            if path.hasPrefix(home + "/Library/") || path.hasSuffix(".app") { continue }
            // Build products and package folders are full of names nobody is looking for.
            if Self.noise.contains(where: path.contains) { continue }
            let name = (path as NSString).lastPathComponent
            let lower = name.lowercased()
            // Names that start with what was typed first, then names with a word that does, then the rest.
            let rank = lower.hasPrefix(wanted) ? 0 : lower.contains(" " + wanted) || lower.contains("-" + wanted) || lower.contains("_" + wanted) ? 1 : 2
            let folder = ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
            found.append((FileHit(path: path, name: name, place: folder), rank, index))
        }
        DebugCommands.log("files “\(text)”: \(query.resultCount) found, \(found.count) usable")
        query.stop()
        isSearching = false
        hits = found.sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }.prefix(Self.maxHits).map(\.hit)
        onResults?()
    }
}

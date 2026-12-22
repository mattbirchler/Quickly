import AppKit
import ImageIO
import Observation
import QuicklyKit
import UniformTypeIdentifiers

/// Watches the clipboard and keeps what's copied. macOS has no notification
/// for a copy, so this checks the clipboard's change count twice a second,
/// which reads one number. Everything after that happens off the main thread.
@Observable
final class ClipboardStore {
    static let shared = ClipboardStore()
    private static let enabledKey = "clipboardHistory", lifetimeKey = "clipboardLifetime", excludedKey = "clipboardExcludedApps"

    private(set) var history = ClipboardHistory()
    private(set) var isLoaded = false
    /// Called on the main thread when the list changes.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onEnabled: ((Bool) -> Void)?

    @ObservationIgnored let board: NSPasteboard
    /// True when a script gave this build a clipboard of its own to test with.
    @ObservationIgnored let isTesting: Bool
    @ObservationIgnored private let files: ClipFiles
    /// Everything on disk happens here, in order.
    @ObservationIgnored private let queue = DispatchQueue(label: "me.birchtree.Quickly.clipboard", qos: .utility)
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastChange = 0
    @ObservationIgnored private var lastPrune = Date.distantPast
    /// Goes up when the history is cleared, so a copy still being read doesn't come back.
    @ObservationIgnored private var generation = 0

    private(set) var enabled: Bool
    var lifetime: ClipLifetime {
        didSet {
            UserDefaults.standard.set(lifetime.rawValue, forKey: Self.lifetimeKey)
            prune()
            onChange?()
        }
    }
    /// Apps whose copies aren't kept.
    private(set) var excluded: [Clip.Source] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(excluded), forKey: Self.excludedKey) }
    }

    /// Whether the person has told macOS not to let Quickly read the clipboard.
    var isDenied: Bool { board.accessBehavior == .alwaysDeny }

    private init() {
        let defaults = UserDefaults.standard
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        lifetime = defaults.string(forKey: Self.lifetimeKey).flatMap(ClipLifetime.init) ?? .month
        excluded = defaults.data(forKey: Self.excludedKey).flatMap { try? JSONDecoder().decode([Clip.Source].self, from: $0) } ?? []
        // A development build keeps its own history, and can be pointed at a
        // named clipboard so a test never touches the real one.
        let isDevelopment = UsageStore.isDevelopment
        let arguments = CommandLine.arguments
        if isDevelopment, let flag = arguments.firstIndex(of: "--pasteboard"), arguments.indices.contains(flag + 1) {
            board = NSPasteboard(name: .init(arguments[flag + 1]))
            isTesting = true
        } else {
            board = .general
            isTesting = false
        }
        let base = isDevelopment ? AppDelegate.supportFolder.appendingPathComponent("debug", isDirectory: true) : AppDelegate.supportFolder
        files = ClipFiles(folder: base.appendingPathComponent("clipboard", isDirectory: true))
    }

    func start() {
        guard enabled, timer == nil else { return }
        lastChange = board.changeCount
        load()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func load() {
        let files = files, generation = generation
        queue.async {
            let loaded = ClipboardHistory(files.load())
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == generation else { return }
                // Anything copied while this was reading goes back on top.
                let recent = history.clips
                history = loaded
                for clip in recent.reversed() { keep(clip, image: nil) }
                isLoaded = true
                prune()
                onChange?()
            }
        }
    }

    /// Lets the disk catch up before the app quits.
    func flush() { queue.sync {} }

    // MARK: Settings

    /// Turning it off deletes what was kept.
    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start() } else {
            timer?.invalidate()
            timer = nil
            clear()
        }
        onEnabled?(on)
    }

    func clear() {
        generation += 1
        history = ClipboardHistory()
        ClipPictures.shared.forgetAll()
        let files = files
        queue.async { files.removeAll() }
        onChange?()
    }

    func remove(_ id: UUID) {
        history.remove(id)
        drop([id])
        onChange?()
    }

    func exclude(_ app: Clip.Source) {
        guard app.id != nil, !isExcluded(app) else { return }
        excluded.append(app)
        excluded.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func include(_ app: Clip.Source) { excluded.removeAll { $0.id == app.id } }

    private func isExcluded(_ app: Clip.Source) -> Bool { excluded.contains { $0.id == app.id } }

    private func prune() {
        lastPrune = Date()
        drop(history.prune(now: lastPrune, keeping: lifetime))
    }

    private func drop(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        ClipPictures.shared.forget(ids)
        let files = files
        queue.async { files.remove(ids) }
    }

    // MARK: Watching

    /// Call after Quickly writes something that isn't a new copy.
    func ignoreChange() { lastChange = board.changeCount }

    private func check() {
        if Date().timeIntervalSince(lastPrune) > 3600 { prune() }
        let count = board.changeCount
        guard count != lastChange else { return }
        lastChange = count
        let types = Set((board.types ?? []).map(\.rawValue))
        // Decided from the labels alone. A password's text is never read.
        guard !types.isEmpty, !ClipboardContents.isPrivate(types) else { return }
        let app = NSWorkspace.shared.frontmostApplication
        let source = app.flatMap { app in
            app.localizedName.map { Clip.Source(id: app.bundleIdentifier, name: $0, path: app.bundleURL?.path) }
        }
        if let source, isExcluded(source) { return }
        read(types: types, from: source)
    }

    private func read(types: Set<String>, from source: Clip.Source?) {
        func data(_ type: NSPasteboard.PasteboardType) -> Data? { types.contains(type.rawValue) ? board.data(forType: type) : nil }
        var contents = ClipboardContents(types: types)
        contents.text = types.contains(NSPasteboard.PasteboardType.string.rawValue) ? board.string(forType: .string) : nil
        contents.rtf = data(.rtf)
        contents.html = data(.html)
        // A GIF comes with a still picture of itself, so it's looked for first.
        for (type, name) in [(.gif, "gif"), (.png, "png"), (.jpeg, "jpg"), (.tiff, "tiff")] as [(NSPasteboard.PasteboardType, String)] {
            if let image = data(type) {
                contents.image = image
                contents.imageType = name
                break
            }
        }
        if types.contains(NSPasteboard.PasteboardType.fileURL.rawValue) {
            contents.files = (board.pasteboardItems ?? []).compactMap { item in
                item.string(forType: .fileURL).flatMap(URL.init(string:)).flatMap { $0.isFileURL ? $0.path : nil }
            }
        }
        let date = Date(), generation = generation
        queue.async { [contents] in
            guard let (clip, image) = Self.clip(from: contents, at: date, source: source) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == generation, enabled else { return }
                keep(clip, image: image)
                prune()
                onChange?()
            }
        }
    }

    /// Measures the picture, and turns a TIFF into a PNG: the same picture at a fraction of the size.
    private nonisolated static func clip(from contents: ClipboardContents, at date: Date, source: Clip.Source?) -> (Clip, Data?)? {
        var contents = contents
        if let data = contents.image, let picture = CGImageSourceCreateWithData(data as CFData, nil) {
            if let info = CGImageSourceCopyPropertiesAtIndex(picture, 0, nil) as? [CFString: Any] {
                contents.imageSize = (info[kCGImagePropertyPixelWidth] as? Int ?? 0, info[kCGImagePropertyPixelHeight] as? Int ?? 0)
            }
            // With files beside it, the TIFF is only Finder's icon for them.
            if contents.imageType == "tiff", contents.files.isEmpty, let png = png(from: picture) {
                contents.image = png
                contents.imageType = "png"
            }
        }
        guard let clip = contents.clip(at: date, from: source), clip.imageType != "tiff" else { return nil }
        return (clip, clip.kind == .image ? contents.image : nil)
    }

    private nonisolated static func png(from picture: CGImageSource) -> Data? {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(out, picture, 0, nil)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }

    private func keep(_ clip: Clip, image: Data?) {
        let kept = history.add(clip)
        save(kept, image: kept.id == clip.id ? image : nil)
    }

    private func save(_ clip: Clip, image: Data? = nil) {
        let files = files
        queue.async {
            do { try files.save(clip, image: image) } catch { NSLog("Quickly: couldn't save a clip: %@", error.localizedDescription) }
        }
    }

    // MARK: Pasting

    func imageURL(_ clip: Clip) -> URL? { files.image(clip) }

    /// Puts a clip back on the clipboard and moves it to the top.
    /// - Parameter plain: leave the formatting out. For files, their paths as text.
    /// - Returns: false when a picture's file is gone.
    func write(_ clip: Clip, plain: Bool = false) -> Bool {
        var items: [NSPasteboardItem] = []
        switch clip.kind {
        case .image:
            guard let url = imageURL(clip), let data = try? Data(contentsOf: url) else { return false }
            let item = NSPasteboardItem()
            item.setData(data, forType: clip.imageType == "gif" ? .gif : clip.imageType == "jpg" ? .jpeg : .png)
            // Some older apps only take a TIFF. It's made if one asks.
            item.setDataProvider(TIFFProvider(data), forTypes: [.tiff])
            items = [item]
        case .file where !plain:
            items = clip.paths.map { path in
                let item = NSPasteboardItem()
                item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
                return item
            }
            items.first?.setString(clip.paths.map { ($0 as NSString).lastPathComponent }.joined(separator: "\n"), forType: .string)
        case .file, .text, .link:
            let item = NSPasteboardItem()
            item.setString(clip.text, forType: .string)
            if clip.kind == .link, !plain { item.setString(clip.text, forType: .URL) }
            if !plain, let rich = clip.rich, let type = clip.richType { item.setData(rich, forType: .init(type)) }
            items = [item]
        }
        board.clearContents()
        let written = board.writeObjects(items)
        ignoreChange()
        if let used = history.use(clip.id, at: Date()) { save(used) }
        onChange?()
        return written
    }
}

extension NSPasteboard.PasteboardType {
    static let jpeg = Self("public.jpeg")
    static let gif = Self("com.compuserve.gif")
}

private final class TIFFProvider: NSObject, NSPasteboardItemDataProvider {
    private let image: Data
    init(_ image: Data) { self.image = image }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if let tiff = NSImage(data: image)?.tiffRepresentation { item.setData(tiff, forType: type) }
    }
}

/// Small versions of copied pictures for the list, and one bigger one for
/// the preview. They're read in the background and never hold up a frame.
final class ClipPictures {
    static let shared = ClipPictures()
    private static let small = 96, large = 1400
    private var thumbnails: [UUID: CGImage] = [:]
    private var preview: (id: UUID, image: CGImage)?
    private var requested = Set<String>()
    var onUpdate: (() -> Void)?

    func thumbnail(_ clip: Clip) -> CGImage? {
        if let image = thumbnails[clip.id] { return image }
        request(clip, size: Self.small)
        return nil
    }

    func preview(_ clip: Clip) -> CGImage? {
        if let preview, preview.id == clip.id { return preview.image }
        request(clip, size: Self.large)
        return thumbnails[clip.id]
    }

    func forget(_ ids: [UUID]) {
        for id in ids { thumbnails[id] = nil }
        if let id = preview?.id, ids.contains(id) { preview = nil }
    }

    func forgetAll() {
        thumbnails = [:]
        preview = nil
    }

    private func request(_ clip: Clip, size: Int) {
        let key = "\(clip.id) \(size)", id = clip.id
        guard let url = ClipboardStore.shared.imageURL(clip), requested.insert(key).inserted else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary
            let image = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
            DispatchQueue.main.async { [self] in
                requested.remove(key)
                // Without an update, a picture still being saved is asked for again on the next draw.
                guard let image else { return }
                if size == Self.small { thumbnails[id] = image } else { preview = (id, image) }
                onUpdate?()
            }
        }
    }
}

import AppKit
import QuartzCore
import QuicklyKit

/// The emoji picker's data: the table that ships in the app, what gets
/// picked most, and the skin tones chosen.
final class EmojiStore {
    private(set) var index = EmojiIndex([])
    private(set) var isLoaded = false
    /// Called on the main thread once the table is read.
    var onLoad: (() -> Void)?

    private var frecency: Frecency
    private let frecencyFile: FrecencyFile
    /// A tone chosen for one emoji in the tray, by its default form.
    private var chosenTones: [String: Int]

    private static let toneKey = "emojiTone"
    private static let chosenTonesKey = "emojiTones"

    /// The tone used wherever one hasn't been chosen: 0 for the default
    /// yellow, 1 (light) through 5 (dark).
    var defaultTone: Int {
        get { UserDefaults.standard.integer(forKey: Self.toneKey) }
        set {
            UserDefaults.standard.set(min(max(newValue, 0), 5), forKey: Self.toneKey)
            if isLoaded { warmPictures() }
        }
    }

    init(supportFolder: URL) {
        frecencyFile = FrecencyFile(url: supportFolder.appendingPathComponent("emoji-frecency.json"))
        frecency = frecencyFile.load()
        chosenTones = UserDefaults.standard.dictionary(forKey: Self.chosenTonesKey) as? [String: Int] ?? [:]
        // About 10 ms of reading and sorting words, kept off the main thread
        // so it never delays the first show.
        DispatchQueue.global(qos: .userInitiated).async {
            let table = Bundle.main.url(forResource: "emoji", withExtension: "tsv")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            let index = EmojiIndex(table: table, canDraw: Self.canDraw)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.index = index
                isLoaded = true
                warmPictures()
                onLoad?()
            }
        }
    }

    /// Has the sheet of emoji pictures drawn in the background, each in
    /// the skin tone it's shown in.
    private func warmPictures() {
        EmojiPictures.shared.prepare(index.all.map(shown))
    }

    /// - Parameter afterColon: typed after a ":" in the launcher.
    func lookUp(_ query: String, afterColon: Bool) -> EmojiMatches {
        index.lookUp(query, afterColon: afterColon, boost: frecency.booster(query: query))
    }

    /// Everything, starting with the ones picked most.
    func browse() -> [EmojiSection] {
        index.browse(boost: frecency.booster(query: ""))
    }

    func tone(for emoji: Emoji) -> Int {
        emoji.hasTones ? chosenTones[emoji.character] ?? defaultTone : 0
    }

    /// The emoji as it will be inserted, in its chosen skin tone.
    func shown(_ emoji: Emoji) -> String {
        emoji.with(tone: tone(for: emoji))
    }

    func setTone(_ tone: Int, for emoji: Emoji) {
        chosenTones[emoji.character] = tone
        UserDefaults.standard.set(chosenTones, forKey: Self.chosenTonesKey)
    }

    func recordPick(_ emoji: Emoji, query: String) {
        frecency.recordPick(emoji.character, query: query)
        frecencyFile.save(frecency)
    }

    /// Whether this Mac's emoji font has a picture for it. An emoji newer
    /// than the font comes out as two glyphs, or in another font.
    private nonisolated static func canDraw(_ emoji: String) -> Bool {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
        let text = NSAttributedString(string: emoji, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(text)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1 else { return false }
        let attributes = CTRunGetAttributes(runs[0]) as NSDictionary
        guard let used = attributes[kCTFontAttributeName as String] else { return false }
        return CTFontCopyPostScriptName(used as! CTFont) as String == "AppleColorEmoji"
    }
}

import AppKit
import QuicklyKit

/// The edited text, shown in the launcher before it goes anywhere. Words
/// that changed are shaded, so an edit nobody asked for is easy to spot.
final class TextEditView: NSView {
    private let scroller = NSScrollView()
    private let textView = NSTextView()
    private let bar = KeyBar()

    private var original = ""
    private var canReplace = false
    private(set) var result = ""
    private(set) var showsOriginal = false
    private enum Stage: Equatable { case working, done, failed(String) }
    private var stage = Stage.done
    private var changes: TextEdit.Changes?
    private var task: Task<Void, Never>?
    private(set) var height: CGFloat = 200

    /// True when there's a finished edit to use.
    var isReady: Bool { stage != .working && !result.isEmpty }
    /// While another change is being typed, Return makes it.
    var typing = false { didSet { if typing != oldValue { refreshBar() } } }

    init() {
        super.init(frame: .zero)
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 18, height: 14)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = .width
        textView.textContainer?.widthTracksTextView = true
        scroller.documentView = textView
        scroller.drawsBackground = false
        scroller.hasVerticalScroller = true
        scroller.scrollerStyle = .overlay
        addSubview(scroller)
        addSubview(bar)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        scroller.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - ClipboardView.barHeight)
        bar.frame = NSRect(x: 0, y: scroller.frame.maxY, width: bounds.width, height: ClipboardView.barHeight)
    }

    /// The height comes from the original and then stays put, so the panel
    /// doesn't jump around as words arrive.
    func begin(with selection: TextSelection) {
        cancel()
        original = selection.text
        canReplace = selection.isEditable
        result = ""
        let room = NSSize(width: LauncherController.width - 46, height: .greatestFiniteMagnitude)
        let needed = NSAttributedString(string: String(original.prefix(6000)), attributes: attributes)
            .boundingRect(with: room, options: [.usesLineFragmentOrigin]).height + 52
        height = min(max(needed, 120), ClipboardView.height - ClipboardView.barHeight).rounded() + ClipboardView.barHeight
    }

    /// A second change works on the result of the first.
    func edit(_ request: String) {
        task?.cancel()
        let source = result.isEmpty ? original : result, previous = result
        typing = false
        showsOriginal = false
        changes = nil
        if let exact = TextEdit.exact(request, on: source) {
            result = exact
            return finish()
        }
        stage = .working
        // Until the first words are in, the text being changed stays up, quieter.
        show(source, dimmed: true)
        refreshBar()
        Spoken.say("Editing", in: self)
        task = Task { [weak self] in
            do {
                for try await text in AppleTextEditor().edit(source, request: request) {
                    guard !Task.isCancelled else { return }
                    self?.result = text
                    self?.show(text)
                }
                guard !Task.isCancelled else { return }
                self?.finish()
            } catch {
                guard !Task.isCancelled, let self else { return }
                // Half an edit is no use. Go back to the last whole one.
                result = previous
                stage = .failed((error as? TextEditFailure)?.message ?? error.localizedDescription)
                show(previous.isEmpty ? original : previous, dimmed: previous.isEmpty)
                refreshBar()
                if case .failed(let message) = stage { Spoken.say(message, in: self) }
            }
        }
    }

    private func finish() {
        stage = .done
        let old = original, new = result
        show(new)
        refreshBar()
        Spoken.say(String(new.prefix(500)), in: self)
        // Comparing two long texts takes a moment, so it's done after they're on screen.
        Task { [weak self] in
            let changes = await Task.detached { TextEdit.changes(from: old, to: new) }.value
            guard let self, result == new, stage == .done else { return }
            self.changes = changes
            if !showsOriginal { show(new) }
            refreshBar()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        stage = .done
        result = ""
        original = ""
        changes = nil
        showsOriginal = false
        typing = false
        textView.string = ""
    }

    func toggleOriginal() {
        guard isReady else { return }
        showsOriginal.toggle()
        show(showsOriginal ? original : result)
        refreshBar()
        Spoken.say(showsOriginal ? "Original" : "Edited", in: self)
    }

    func scroll(by lines: CGFloat) {
        let clip = scroller.contentView
        let limit = max(0, textView.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: min(max(clip.bounds.minY + lines * 44, 0), limit)))
        scroller.reflectScrolledClipView(clip)
    }

    func applyTheme() {
        if !original.isEmpty { show(showsOriginal || result.isEmpty ? original : result) }
        bar.needsDisplay = true
    }

    private var attributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        return [.font: NSFont.instrument(ofSize: 15), .foregroundColor: QuicklyStyle.text, .paragraphStyle: style]
    }

    private func show(_ text: String, dimmed: Bool = false) {
        let shown = NSMutableAttributedString(string: text, attributes: attributes)
        if dimmed { shown.addAttribute(.foregroundColor, value: QuicklyStyle.muted, range: NSRange(location: 0, length: shown.length)) }
        if !showsOriginal, !dimmed, let changes, !changes.isRewrite {
            for range in changes.added where NSMaxRange(range) <= shown.length {
                shown.addAttribute(.backgroundColor, value: QuicklyStyle.highlight.withAlphaComponent(0.16), range: range)
            }
        }
        textView.textStorage?.setAttributedString(shown)
    }

    private func refreshBar() {
        let name: String
        switch stage {
        case .working: name = "Editing on this Mac…"
        case .failed(let message): name = message
        case .done where showsOriginal: name = "Original"
        case .done:
            if result == original { name = "Nothing changed" }
            else if let changes, !changes.isRewrite {
                let count = max(changes.added.count, changes.removed)
                name = count == 0 ? "Edited" : count == 1 ? "1 word changed" : "\(count) words changed"
            } else { name = "Edited" }
        }
        // Listed from the right, so the main one is last and ends up on the left.
        var keys = ["esc Back"]
        if typing { keys.append("↩ Change it") } else if isReady {
            if case .failed = stage {} else { keys.append(showsOriginal ? "space Edited" : "space Original") }
            keys.append(canReplace ? "⌥↩ Copy" : "⌥↩ Replace")
            keys.append(canReplace ? "↩ Replace" : "↩ Copy")
        }
        bar.show(name: name, keys: keys)
    }

    override func isAccessibilityElement() -> Bool { false }
}

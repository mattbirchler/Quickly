import AppKit
import QuartzCore
import QuicklyKit

/// The launcher: shows and hides the panel, turns each keystroke into rows,
/// and acts on the row that gets picked.
///
/// Everything here runs on the main thread inside the event that caused it.
/// Nothing on this path touches the disk, the network or another process.
final class LauncherController: NSObject, NSTextFieldDelegate {
    static let width: CGFloat = 680
    static let fieldHeight: CGFloat = 58
    static let maxRows = 8
    /// Clear space around the glass, inside the window, for the shadow.
    static let margin: CGFloat = 56
    static let windowSize = NSSize(
        width: width + margin * 2,
        height: fieldHeight + ResultsView.height(for: maxRows) + footerHeight + margin * 2)
    #if DEBUG
    static let footerHeight: CGFloat = 20
    #else
    static let footerHeight: CGFloat = 0
    #endif

    private let catalog: AppCatalog
    private let panel = LauncherPanel()
    private let glass = NSGlassEffectView()
    private let content = FlippedView()
    private let field = QueryField()
    private let divider = NSBox()
    private let results = ResultsView()
    private let footer = NSTextField(labelWithString: "")
    private var hideGeneration = 0
    private var showStarted: TimeInterval = 0
    private var frameLink: CADisplayLink?
    private(set) var isVisible = false
    /// Milliseconds the last show spent in our own code.
    private var showWork = 0.0

    init(catalog: AppCatalog) {
        self.catalog = catalog
        super.init()
        buildViews()
        panel.onResignKey = { [weak self] in self?.hide() }
        panel.onQuickPick = { [weak self] in self?.activate(row: $0) }
        results.onActivate = { [weak self] in self?.activate(row: $0) }
        IconCache.shared.onUpdate = { [weak self] in
            guard let self, isVisible else { return }
            results.needsDisplay = true
        }
        #if DEBUG
        Perf.shared.onChange = { [weak self] in self?.footer.stringValue = Perf.shared.summary }
        #endif
        prewarm()
    }

    private func buildViews() {
        glass.cornerRadius = 22
        // Plain glass lets too much of a busy window through to read text
        // against. A wash of the window color keeps the glass look and the
        // contrast.
        glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.45)
        glass.contentView = content
        panel.setContentSize(Self.windowSize)
        let root = ShadowView(frame: NSRect(origin: .zero, size: Self.windowSize))
        root.onClickOutside = { [weak self] in self?.hide() }
        root.addSubview(glass)
        panel.contentView = root

        field.delegate = self
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = NSColor.labelColor.withAlphaComponent(0.10)
        divider.isHidden = true
        footer.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        footer.textColor = .tertiaryLabelColor
        footer.alignment = .right
        content.addSubview(field)
        content.addSubview(divider)
        content.addSubview(results)
        content.addSubview(footer)
        layoutContent(rows: 0)
    }

    /// Puts the window on screen once, invisibly, with a full list in it, so
    /// the first real show doesn't pay for creating the window, its layers,
    /// the glyphs, or the matcher's buffers. It stays up for a few frames so
    /// the render server really draws it.
    private func prewarm() {
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        position()
        panel.orderFrontRegardless()
        panel.makeFirstResponder(field)
        update(query: "s")
        panel.displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
            guard !isVisible else {
                panel.ignoresMouseEvents = false
                return
            }
            update(query: "")
            panel.orderOut(nil)
            panel.alphaValue = 1
            panel.ignoresMouseEvents = false
        }
    }

    // MARK: Showing and hiding

    func toggle(at time: TimeInterval = CACurrentMediaTime()) {
        if isVisible { hide() } else { show(at: time) }
    }

    func show(at time: TimeInterval = CACurrentMediaTime()) {
        showStarted = time
        hideGeneration += 1
        isVisible = true
        field.stringValue = ""
        update(query: "")
        position()
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)
        if panel.firstResponder !== field.currentEditor() { panel.makeFirstResponder(field) }
        animateIn()
        measureFirstFrame()
        showWork = (CACurrentMediaTime() - time) * 1000
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        hideGeneration += 1
        let generation = hideGeneration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hideGeneration == generation else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    /// Centered on the screen the pointer is on, with the field about 40% of
    /// the way down. The list grows downward from there, so the field never
    /// moves while typing.
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let height = Self.windowSize.height
        let top = screen.frame.maxY - screen.frame.height * 0.4 + Self.fieldHeight / 2 + Self.margin
        let origin = NSPoint(x: (screen.frame.midX - panel.frame.width / 2).rounded(), y: (top - height).rounded())
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    private func animateIn() {
        guard let layer = panel.contentView?.layer else { return }
        layer.removeAllAnimations()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.10
        layer.add(fade, forKey: "fade")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // Scale from 96% around the center while rising 8 points.
        let bounds = layer.bounds
        var start = CATransform3DMakeTranslation(bounds.midX, bounds.midY - 8, 0)
        start = CATransform3DScale(start, 0.96, 0.96, 1)
        start = CATransform3DTranslate(start, -bounds.midX, -bounds.midY, 0)
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = start
        spring.toValue = CATransform3DIdentity
        spring.mass = 1
        spring.stiffness = 520
        spring.damping = 38
        spring.duration = 0.18
        layer.add(spring, forKey: "arrive")
    }

    /// Records how long after the key press the panel's first frame goes to
    /// the display.
    private func measureFirstFrame() {
        frameLink?.invalidate()
        let link = panel.contentView?.displayLink(target: self, selector: #selector(firstFrame(_:)))
        link?.add(to: .main, forMode: .common)
        frameLink = link
    }

    @objc private func firstFrame(_ link: CADisplayLink) {
        Perf.shared.recordShow((link.targetTimestamp - showStarted) * 1000)
        if DebugCommands.isInstalled {
            DebugCommands.log(String(format: "show: work %.2f ms, first callback at %.2f ms, frame on display at %.2f ms, refresh %.1f ms",
                                     showWork, (link.timestamp - showStarted) * 1000, (link.targetTimestamp - showStarted) * 1000,
                                     (link.targetTimestamp - link.timestamp) * 1000))
        }
        link.invalidate()
        frameLink = nil
    }

    // MARK: Typing

    func controlTextDidChange(_ notification: Notification) {
        update(query: field.stringValue)
        results.displayIfNeeded()
        if panel.lastKeyDown > 0 {
            Perf.shared.recordSearch((CACurrentMediaTime() - panel.lastKeyDown) * 1000)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)):
            results.moveSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)):
            results.moveSelection(by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            activate(row: results.selection)
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
        default:
            return false
        }
        return true
    }

    private func update(query: String) {
        var rows: [LauncherRow] = []
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            if let answer = Calculator.answer(for: trimmed) {
                rows.append(LauncherRow(icon: .symbol("equal.circle.fill"), title: answer.display,
                                        detail: "Copy", action: .copy(answer.copyable)))
            }
            for hit in catalog.search(trimmed, limit: Self.maxRows - rows.count - 1) {
                rows.append(LauncherRow(icon: hit.item.iconPath.map { .file($0) } ?? .symbol("app.dashed"),
                                        title: hit.item.title, matches: hit.titleMatches,
                                        detail: hit.item.kind == .settingsPane ? "Settings" : "",
                                        isRunning: catalog.isRunning(hit.item), action: .open(hit.item)))
            }
            rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: "Search with Spotlight",
                                    detail: "Files", action: .spotlight(trimmed)))
        }
        results.show(rows)
        layoutContent(rows: rows.count)
    }

    private func layoutContent(rows: Int) {
        let listHeight = ResultsView.height(for: rows)
        let height = Self.fieldHeight + listHeight + (rows > 0 ? Self.footerHeight : 0)
        // The window is always as tall as the longest list, and only the
        // glass inside it changes size. Resizing the window itself costs
        // about 10 ms; moving a view costs almost nothing.
        let glassFrame = NSRect(x: Self.margin, y: Self.windowSize.height - Self.margin - height, width: Self.width, height: height)
        if glass.frame != glassFrame {
            glass.frame = glassFrame
            (panel.contentView as? ShadowView)?.shape = glassFrame
        }
        let lineHeight = ceil(QueryField.textFont.ascender - QueryField.textFont.descender + QueryField.textFont.leading)
        field.frame = NSRect(x: 22, y: ((Self.fieldHeight - lineHeight) / 2).rounded(), width: Self.width - 44, height: lineHeight)
        divider.frame = NSRect(x: 0, y: Self.fieldHeight - 1, width: Self.width, height: 1)
        divider.isHidden = rows == 0
        // Always full height (the glass clips it), so its backing store is
        // made once instead of every time the row count changes.
        let fullHeight = ResultsView.height(for: Self.maxRows)
        if results.frame.height != fullHeight {
            results.frame = NSRect(x: 0, y: Self.fieldHeight, width: Self.width, height: fullHeight)
        }
        footer.frame = NSRect(x: 16, y: Self.fieldHeight + listHeight, width: Self.width - 38, height: Self.footerHeight - 6)
        footer.isHidden = rows == 0 || Self.footerHeight == 0
    }

    // MARK: Picking

    private func activate(row index: Int) {
        guard results.rows.indices.contains(index) else { return }
        let row = results.rows[index]
        let query = field.stringValue
        switch row.action {
        case .open(let item):
            catalog.open(item, query: query)
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .spotlight(let text):
            NSWorkspace.shared.showSearchResults(forQueryString: text)
        }
        hide()
    }

    // MARK: Development

    /// Types into the field as if from the keyboard. Used by the benchmark.
    func simulateTyping(_ text: String) {
        field.stringValue = text
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        let start = CACurrentMediaTime()
        update(query: text)
        let updated = CACurrentMediaTime()
        results.displayIfNeeded()
        let drawn = CACurrentMediaTime()
        Perf.shared.recordSearch((drawn - start) * 1000)
        guard DebugCommands.isInstalled else { return }
        DebugCommands.log(String(format: "%@: update %.2f ms, draw %.2f ms", text, (updated - start) * 1000, (drawn - updated) * 1000))
    }

    func pickSelection() { activate(row: results.selection) }

    var rowTitles: [String] { results.rows.map(\.title) }
    var windowNumber: Int { panel.windowNumber }
}

/// A plain view with its origin at the top left.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The window's root view. It draws the soft shadow around the glass (the
/// system's window shadow would be a square around a rounded panel) and
/// treats a click in the clear margin as a click outside.
final class ShadowView: NSView {
    private let shadowLayer = CALayer()
    private let cutout = CAShapeLayer()
    var onClickOutside: (() -> Void)?

    /// The rounded rectangle casting the shadow, in this view's coordinates.
    var shape: NSRect = .zero {
        didSet { updateShadow() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.30
        shadowLayer.shadowRadius = 26
        shadowLayer.shadowOffset = CGSize(width: 0, height: -12)
        // Only the part outside the glass, so it doesn't darken the glass.
        cutout.fillRule = .evenOdd
        shadowLayer.mask = cutout
        layer?.addSublayer(shadowLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateShadow() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.frame = bounds
        let rounded = CGPath(roundedRect: shape, cornerWidth: 22, cornerHeight: 22, transform: nil)
        shadowLayer.shadowPath = rounded
        let outside = CGMutablePath()
        outside.addRect(bounds)
        outside.addPath(rounded)
        cutout.frame = bounds
        cutout.path = outside
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        onClickOutside?()
    }
}

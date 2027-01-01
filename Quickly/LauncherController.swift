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
    static let fieldHeight: CGFloat = 78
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

    /// What the panel opened as. Typing ":" in the launcher shows the emoji
    /// grid too, without changing this.
    enum Mode {
        case launcher
        case emoji
        case clipboard

        /// What the empty field says, and what VoiceOver calls it.
        var label: String {
            switch self {
            case .launcher: "Search apps, files and skills"
            case .emoji: "Search emoji"
            case .clipboard: "Search what you copied"
            }
        }
    }

    var onHome: (() -> Void)?
    var onTheme: ((String) -> Void)?
    private let catalog: AppCatalog
    private let emoji: EmojiStore
    private var mode = Mode.launcher
    private var showsGrid = false
    private let grid: EmojiGridView
    private var showsClips = false
    private let clips = ClipboardView()
    /// Text selected in the app in front when the launcher opened. It's only
    /// ever held here, and forgotten when the launcher closes.
    private var selection: TextSelection?
    private var showsEdit = false
    private let menus = MenuReader()
    private let windows = WindowList()
    /// True while the list of open windows is what's showing.
    private var usesWindows = false
    /// True while what's typed is also being looked for in the front app's menus.
    private var usesMenus = false
    private let editor = TextEditView()
    /// What was typed to start the edit, to go back to.
    private var editedFrom = ""
    private var lastEditorWarm: CFTimeInterval = -1000
    /// Whichever list is showing.
    private var list: NSView { showsEdit ? editor : showsClips ? clips : showsGrid ? grid : results }
    private let panel = LauncherPanel()
    private let glass = NSView()
    private let voice = Dictation()
    /// Called when dictation starts, stops or changes stage.
    var onListening: (() -> Void)?
    var isListening: Bool { voice.phase == .listening }
    private let voiceButton = VoiceButton()
    private let waveform = VoiceWaveform()
    private var resultsHeight: CGFloat = 0
    private let content = FlippedView()
    private let field = QueryField()
    private let prompt = QueryPrompt()
    private let mark = StatusMarkView()
    /// What the logo shows. The menu bar icon shows the same.
    func showStatus(_ light: StatusLight) {
        mark.show(light)
        // A card that's counting down has a new picture each second.
        if case .counting = light.ring, isVisible, showingHome { results.needsDisplay = true }
    }
    private let pixels = PixelBackdrop()
    /// True while the query starts with "!" and Return runs it as a command.
    private var isTerminal = false
    private var prompts = LauncherPrompts()
    private let history = LauncherHistory.shared
    private let historyLabel = NSTextField(labelWithString: "")
    private let editorContainer = NSView()
    private let preview = DictationPreview()
    private var previousWords = ""
    private var press = LauncherPress()
    private var holdTask: Task<Void, Never>?
    private var dictatingByHold = false
    private let divider = NSBox()
    private let results = ResultsView()
    private let scroller = NSScrollView()
    private let homeButton = NSButton()
    private let actionsButton = LauncherActionsButton()
    private var showingHome = false
    private let footer = NSTextField(labelWithString: "")
    private var hideGeneration = 0
    private var noteGeneration = 0
    private var lastRouterWarm: CFTimeInterval = -1000
    private var showStarted: TimeInterval = 0
    private var frameLink: CADisplayLink?
    private(set) var isVisible = false
    /// Milliseconds the last show spent in our own code.
    private var showWork = 0.0
    private var isPrewarming = false

    init(catalog: AppCatalog, emoji: EmojiStore) {
        self.catalog = catalog
        self.emoji = emoji
        grid = EmojiGridView(store: emoji)
        super.init()
        buildViews()
        TerminalStore.shared.refresh()
        ThemeStore.shared.onApply = { [weak self] in self?.refreshTheme() }
        grid.onPick = { [weak self] in self?.pickEmoji(at: $0) }
        grid.onPickVersion = { [weak self] in self?.pickEmoji($0) }
        clips.onPick = { [weak self] in self?.paste($0, plain: $1) }
        ClipboardStore.shared.onChange = { [weak self] in self?.clipsChanged() }
        panel.onPreview = { [weak self] isSpace in
            if let self, showsEdit, !voice.active, !isSpace || field.stringValue.isEmpty {
                editor.toggleOriginal()
                return true
            }
            guard let self, showsClips, !voice.active, !isSpace || field.stringValue.isEmpty, clips.selectedClip != nil else { return false }
            clips.togglePreview()
            return true
        }
        emoji.onLoad = { [weak self] in
            guard let self else { return }
            if isVisible {
                if showsGrid { update(query: field.stringValue) }
            } else if !isPrewarming {
                prewarmGrid()
            }
        }
        panel.onResignKey = { [weak self] in
            if DebugCommands.isInstalled, self?.watching != nil {
                DebugCommands.log("\(Date().formatted(date: .omitted, time: .standard)) launcher lost the keyboard while following a build; front app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?") key window: \(NSApp.keyWindow?.title ?? "none")")
            }
            self?.hide()
        }
        SkillCenter.shared.observe { [weak self] in self?.buildChanged() }
        SkillCenter.shared.onQuestion = { [weak self] id in self?.questionArrived(id) }
        SkillCenter.shared.isWatched = { [weak self] id in self?.watching == id && self?.isVisible == true }
        panel.onDictate = { [weak self] in self?.dictate() }
        voice.onChange = { [weak self] in
            self?.updateVoiceButton()
            self?.onListening?()
        }
        voice.onLevel = { [weak self] in
            self?.waveform.append($0)
            self?.mark.hear($0)
        }
        voice.onPreview = { [weak self] in self?.previewDictation($0) }
        voice.onText = { [weak self] in self?.insertDictation($0) }
        panel.onQuickPick = { [weak self] in self?.pickRow($0) }
        panel.onAsk = { [weak self] in self?.ask() }
        files.onResults = { [weak self] in self?.filesArrived() }
        AgendaStore.shared.onChange = { [weak self] in self?.agendaArrived() }
        CurrencyStore.shared.prepare()
        CurrencyStore.shared.onChange = { [weak self] in self?.ratesArrived() }
        panel.onPin = { [weak self] in
            guard let self, !showsGrid, !showsClips, !showsEdit else { return }
            togglePin(at: results.selection)
        }
        results.onTogglePin = { [weak self] in self?.togglePin(at: $0) }
        panel.onHome = { [weak self] in self?.customizeHome() }
        results.onCustomize = panel.onHome
        HomeStore.shared.onChange = { [weak self] in self?.refreshHome() }
        results.onActivate = { [weak self] in self?.pickRow($0) }
        results.onHover = { [weak self] in self?.refreshField() }
        IconCache.shared.onUpdate = { [weak self] in
            guard let self, isVisible else { return }
            results.needsDisplay = true
        }
        #if DEBUG
        Perf.shared.onChange = { [weak self] in self?.footer.stringValue = DebugCommands.forScreenshots ? "" : Perf.shared.summary }
        #endif
        prewarm()
        // Once more when the apps and their icons are in: the first pass
        // runs before the index has anything to list, and the first real
        // keystroke would pay for drawing eight rows cold (about 25 ms).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, !isVisible, !isPrewarming else { return }
            prewarm()
        }
    }

    /// What the empty field says.
    private var emptyLabel: String {
        if showsEdit { return "Ask for another change" }
        if mode != .launcher { return mode.label }
        return selection == nil ? prompts.current : "Search, or edit the selected text"
    }

    @objc private func customizeHome() {
        guard !voice.active, !showsEdit else { return }
        onHome?()
    }

    private func togglePin(at index: Int) {
        guard !voice.active, results.rows.indices.contains(index), let id = results.rows[index].pinID else { return }
        let title = results.rows[index].title
        HomeStore.shared.hidden.remove(id)
        HomeStore.shared.activeLayout.togglePin(id)
        let pinned = HomeStore.shared.activeLayout.pins.contains(id)
        ToastCenter.shared.show(Toast(symbol: pinned ? "pin.fill" : "pin.slash", title: title,
                                     message: pinned ? "Pinned to Home" : "Removed from Home", duration: 2))
    }

    func refreshHome() {
        guard isVisible, showingHome, !voice.active else { return }
        keptSelection = results.selectedRow
        update(query: field.stringValue)
        keptSelection = nil
    }

    private func refreshTheme() {
        ResultsView.refreshSymbols()
        let radius = QuicklyStyle.launcherRadius
        glass.layer?.cornerRadius = radius
        (panel.contentView as? ShadowView)?.cornerRadius = radius
        content.needsDisplay = true
        field.font = isTerminal ? QueryField.terminalFont : QueryField.textFont
        pixels.needsDisplay = true
        field.textColor = QuicklyStyle.text
        prompt.text = QueryField.placeholder(emptyLabel)
        mark.color = QuicklyStyle.highlight
        divider.fillColor = QuicklyStyle.text.withAlphaComponent(0.13)
        updateVoiceButton()
        grid.applyTheme()
        clips.applyTheme()
        editor.applyTheme()
        if isVisible { update(query: field.stringValue) }
    }

    private func buildViews() {
        glass.wantsLayer = true
        glass.layer?.cornerRadius = QuicklyStyle.launcherRadius
        glass.layer?.masksToBounds = true
        content.autoresizingMask = [.width, .height]
        glass.addSubview(content)
        panel.setContentSize(Self.windowSize)
        let root = ShadowView(frame: NSRect(origin: .zero, size: Self.windowSize))
        root.cornerRadius = QuicklyStyle.launcherRadius
        root.onClickOutside = { [weak self] in self?.hide() }
        root.addSubview(glass)
        panel.contentView = root

        field.delegate = self
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = QuicklyStyle.text.withAlphaComponent(0.13)
        divider.isHidden = true
        // Decoration and the development timing line: nothing for VoiceOver to stop on.
        divider.setAccessibilityElement(false)
        footer.cell?.setAccessibilityElement(false)
        setFieldLabel("Search apps, files and skills")
        footer.font = .instrument(ofSize: 10, weight: .regular)
        footer.textColor = .tertiaryLabelColor
        footer.alignment = .right
        mark.frame = NSRect(x: 24, y: 24, width: 29, height: 29).insetBy(dx: -StatusMarkView.margin, dy: -StatusMarkView.margin)
        mark.color = QuicklyStyle.highlight
        mark.setAccessibilityElement(false)
        pixels.frame = NSRect(x: 0, y: 0, width: Self.width, height: PixelBackdrop.height)
        content.addSubview(pixels)
        content.addSubview(mark)
        content.addSubview(editorContainer)
        editorContainer.addSubview(field)
        prompt.setAccessibilityElement(false)
        editorContainer.addSubview(prompt)
        ghost.setAccessibilityElement(false)
        editorContainer.addSubview(ghost)
        NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: nil) { [weak self] note in
            // The caret moved by itself, with no typing: what's offered depends on where it is.
            guard let self, isVisible, let editor = field.currentEditor(), note.object as AnyObject? === editor,
                  ghost.isShowing != caretIsAtEnd || values != nil else { return }
            refreshField()
        }
        preview.isHidden = true
        content.addSubview(preview)
        historyLabel.font = .instrument(ofSize: 12, weight: .medium)
        historyLabel.alignment = .center
        historyLabel.toolTip = "↑ Older entries   ↓ Newer entries"
        historyLabel.isHidden = true
        content.addSubview(historyLabel)
        voiceButton.target = self
        voiceButton.action = #selector(dictate)
        content.addSubview(voiceButton)
        waveform.frame = NSRect(x: 24, y: Self.fieldHeight, width: Self.width - 48, height: 94)
        waveform.isHidden = true
        waveform.setAccessibilityElement(false)
        content.addSubview(waveform)
        homeButton.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Customize Home")
        homeButton.imagePosition = .imageOnly
        homeButton.isBordered = false
        homeButton.toolTip = "Customize Home (⌘,)"
        homeButton.setAccessibilityLabel("Customize Home")
        homeButton.target = self
        homeButton.action = #selector(customizeHome)
        homeButton.isHidden = true
        content.addSubview(homeButton)
        actionsButton.isBordered = false
        actionsButton.title = "⌘K"
        actionsButton.toolTip = "Actions (⌘K)"
        actionsButton.setAccessibilityLabel("Actions")
        actionsButton.target = self
        actionsButton.action = #selector(showActions)
        content.addSubview(actionsButton)
        updateVoiceButton()
        content.addSubview(divider)
        scroller.drawsBackground = false
        scroller.borderType = .noBorder
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.scrollerStyle = .overlay
        scroller.verticalScrollElasticity = .none
        scroller.horizontalScrollElasticity = .none
        scroller.documentView = results
        content.addSubview(scroller)
        grid.isHidden = true
        content.addSubview(grid)
        clips.isHidden = true
        content.addSubview(clips)
        editor.isHidden = true
        content.addSubview(editor)
        menus.onRead = { [weak self] in self?.menusArrived() }
        windows.onRead = { [weak self] in self?.windowsArrived() }
        content.addSubview(footer)
        layoutContent(listHeight: 0)
    }

    /// Puts the window on screen once, invisibly, with a full list in it, so
    /// the first real show doesn't pay for creating the window, its layers,
    /// the glyphs, or the matcher's buffers. It stays up for a few frames so
    /// the render server really draws it.
    private func prewarm() {
        isPrewarming = true
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        position()
        panel.orderFrontRegardless()
        panel.makeFirstResponder(field)
        update(query: "s")
        panel.displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
            guard !isVisible else { return endPrewarm() }
            if emoji.isLoaded { prewarmGrid() } else { endPrewarm() }
        }
    }

    /// The same for the emoji grid, once the table is read: its first page
    /// drawn where nobody can see it, so the emoji font's pictures are
    /// decoded before the picker first opens.
    private func prewarmGrid() {
        isPrewarming = true
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        position()
        panel.orderFrontRegardless()
        showEmoji(matching: "")
        panel.displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in endPrewarm() }
    }

    private func endPrewarm() {
        isPrewarming = false
        panel.ignoresMouseEvents = false
        guard !isVisible else { return }
        update(query: "")
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    // MARK: Showing and hiding

    /// A tap pays no delay when opening. When already open, defer closing
    /// until key-up so a hold can dictate into the current query.
    func shortcutPressed(at time: TimeInterval) {
        guard holdTask == nil else { return }
        let alreadyOpen = isVisible && mode == .launcher
        if press.press(isOpen: alreadyOpen) == .open { show(.launcher, at: time, fromShortcut: true) }
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, isVisible, panel.isKeyWindow,
                  !voice.active, press.hold() == .start else { return }
            dictatingByHold = true
            noteGeneration += 1
            voice.toggle()
        }
    }

    /// A modal permission prompt or shortcut re-registration can take
    /// focus before Carbon reports key-up. Don't leave a stale hold.
    private func cancelPress() {
        holdTask?.cancel()
        holdTask = nil
        press = LauncherPress()
    }

    func shortcutReleased() {
        holdTask?.cancel()
        holdTask = nil
        switch press.release() {
        case .close: hide()
        case .finish:
            if dictatingByHold && voice.active { voice.toggle() }
        default: break
        }
    }

    /// The shortcut for a mode opens it, closes it if it's the one showing,
    /// and switches to it if the other one is.
    func toggle(_ mode: Mode = .launcher, at time: TimeInterval = CACurrentMediaTime()) {
        if isVisible, self.mode == mode { hide() } else { show(mode, at: time) }
    }

    func show(_ mode: Mode = .launcher, at time: TimeInterval = CACurrentMediaTime(), fromShortcut: Bool = false) {
        if !fromShortcut { press.cancel() }
        voice.cancel()
        showStarted = time
        hideGeneration += 1
        endEdit()
        selection = nil
        menus.reset()
        windows.reset()
        if mode == .launcher {
            readSelection()
            AgendaStore.shared.reset()
            catalog.refreshShortcuts()
            HomeStore.shared.beginSession()
            prompts.advance()
        }
        prompt.text = QueryField.placeholder(emptyLabel)
        let wasVisible = isVisible
        isVisible = true
        if mode != self.mode {
            self.mode = mode
            setFieldLabel(mode.label)
        }
        if mode == .emoji { grid.pickLabel = Paster.isAllowed ? "Paste" : "Copy" }
        endRecall()
        movedSelection = false
        field.stringValue = ""
        update(query: "")
        guard !wasVisible else { return }
        switch mode {
        case .launcher: Usage.record(.launcherOpened)
        case .emoji: Usage.record(.emojiPickerOpened)
        case .clipboard: Usage.record(.clipboardOpened)
        }
        position()
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)
        if panel.firstResponder !== field.currentEditor() { panel.makeFirstResponder(field) }
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = QuicklyStyle.highlight
            editor.selectedTextAttributes = [.backgroundColor: QuicklyStyle.selected, .foregroundColor: QuicklyStyle.text]
        }
        mark.open()
        animateIn()
        measureFirstFrame()
        // Draw now, inside this event, not when the run loop next gets to it.
        panel.displayIfNeeded()
        showWork = (CACurrentMediaTime() - time) * 1000
        if DebugCommands.isInstalled {
            let before = CACurrentMediaTime()
            CATransaction.flush()
            DebugCommands.log(String(format: "flush %.2f ms (%@)", (CACurrentMediaTime() - before) * 1000, "\(mode)"))
        }
    }

    /// Off screen at once, with no fade, so the app in front has the
    /// keyboard back before a paste is sent to it.
    private func noteMiss() {
        guard let missed = missCandidate, mode == .launcher else { return }
        missCandidate = nil
        MissStore.shared.record(missed)
        Usage.record(.searchMiss)
    }

    func hideNow() {
        guard isVisible else { return }
        endEdit()
        selection = nil
        watching = nil
        noteMiss()
        isVisible = false
        cancelPress()
        voice.cancel()
        hideGeneration += 1
        panel.orderOut(nil)
    }

    func hide() {
        guard isVisible else { return }
        selection = nil
        watching = nil
        noteMiss()
        isVisible = false
        cancelPress()
        voice.cancel()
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
                self.endEdit()
            }
        }
    }

    /// Where the top of the field goes on a screen: high enough that the
    /// launcher is vertically centered once a full list is showing.
    static func fieldTop(on screen: NSScreen) -> CGFloat {
        let visible = screen.visibleFrame
        let fullHeight = windowSize.height - margin * 2
        return min(visible.maxY - 10, visible.midY + fullHeight / 2)
    }

    /// Centered on the screen the pointer is on. The list grows downward
    /// from the field, so the field never moves while typing.
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let top = Self.fieldTop(on: screen) + Self.margin
        let origin = NSPoint(x: (screen.visibleFrame.midX - panel.frame.width / 2).rounded(), y: (top - Self.windowSize.height).rounded())
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    private func animateIn() {
        guard let layer = panel.contentView?.layer else { return }
        LauncherMotion.enter(root: layer, glass: glass.frame, mark: mark.layer, rim: content.rim)
    }

    /// Capture only our own visible surface, never the transparent margins
    /// of the backing window or anything on the desktop.
    func settingsOrigin() -> SettingsTransition.Origin? {
        guard isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let image = content.foregroundSnapshot() else { return nil }
        let frame = panel.convertToScreen(content.convert(content.bounds, to: nil))
        return SettingsTransition.Origin(frame: frame, image: image)
    }

    var visibleScreen: NSScreen? { isVisible ? panel.screen : nil }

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

    @objc private func dictate() {
        guard isVisible, panel.isKeyWindow else { return }
        press.cancel()
        noteGeneration += 1
        voice.toggle()
    }

    private func updateVoiceButton() {
        let progress = voice.phase == .preparing ? withObservationTracking {
            SpeechModel.shared.progress
        } onChange: { [weak self] in
            Task { @MainActor in
                if self?.voice.phase == .preparing { self?.updateVoiceButton() }
            }
        } : nil
        if !voice.active {
            dictatingByHold = false
            previousWords = ""
            preview.clear()
            editorContainer.alphaValue = 1
        }
        voiceButton.display(voice.phase, progress: progress, held: dictatingByHold)
        homeButton.isHidden = !showingHome || voice.active
        homeButton.contentTintColor = QuicklyStyle.muted
        let width = voice.active ? 166.0 : 76.0
        voiceButton.frame = NSRect(x: Self.width - width - 22, y: 21, width: width, height: 36)
        actionsButton.isHidden = voice.active
        actionsButton.frame = NSRect(x: voiceButton.frame.minX - 53, y: 21, width: 44, height: 36)
        actionsButton.needsDisplay = true
        actionsButton.attributedTitle = NSAttributedString(string: "⌘K", attributes: [
            .font: NSFont.instrument(ofSize: 13, weight: .medium), .foregroundColor: QuicklyStyle.muted
        ])
        homeButton.frame = NSRect(x: actionsButton.frame.minX - 39, y: 22, width: 34, height: 34)
        layoutQuery()
        let metering = voice.phase == .listening || voice.phase == .decoding
        if waveform.isHidden == metering {
            waveform.isHidden = !metering
            waveform.reset()
            layoutContent(listHeight: resultsHeight)
        }
        if voice.phase == .listening {
            Spoken.say(dictatingByHold ? "Listening. Release to finish." : "Listening. Command D to finish.", in: voiceButton)
        }
    }

    private func layoutQuery() {
        var trailing = (voice.active ? voiceButton : homeButton.isHidden ? actionsButton : homeButton).frame.minX
        historyLabel.isHidden = history.position == 0 || voice.active
        if !historyLabel.isHidden {
            historyLabel.textColor = QuicklyStyle.muted
            historyLabel.stringValue = "↑  \(history.position) / \(history.entries.count)  ↓"
            historyLabel.setAccessibilityLabel("History entry \(history.position) of \(history.entries.count)")
            historyLabel.frame = NSRect(x: trailing - 89, y: 31, width: 84, height: 17)
            trailing = historyLabel.frame.minX
        }
        let lineHeight = ceil(max(field.intrinsicContentSize.height, QueryField.textFont.ascender - QueryField.textFont.descender + QueryField.textFont.leading))
        editorContainer.frame = NSRect(x: 69, y: ((Self.fieldHeight - lineHeight) / 2).rounded(),
                                        width: trailing - 80, height: lineHeight)
        field.frame = editorContainer.bounds
        prompt.frame = editorContainer.bounds
        ghost.frame = editorContainer.bounds
        preview.frame = editorContainer.frame
    }

    /// Present partial decodes in place, without touching the original
    /// selection, triggering searches, or putting guesses on the undo stack.
    private func previewDictation(_ speech: String) {
        guard voice.phase == .listening, let editor = field.currentEditor() as? NSTextView,
              let words = DictatedQuery.insertion(speech, in: editor.string, replacing: editor.selectedRange()) else { return }
        let stable = DictatedQuery.stablePrefix(previous: previousWords, current: words)
        previousWords = words
        let selection = editor.selectedRange()
        let line = NSMutableAttributedString(string: (editor.string as NSString).replacingCharacters(in: selection, with: words),
                                             attributes: [.font: field.font ?? QueryField.textFont, .foregroundColor: QuicklyStyle.text])
        let start = selection.location + (words.hasPrefix(" ") ? 1 : 0) + stable.utf16.count
        let end = selection.location + words.utf16.count
        line.addAttributes([.foregroundColor: QuicklyStyle.muted,
                            .underlineStyle: NSUnderlineStyle.single.union(.patternDot).rawValue],
                           range: NSRange(location: start, length: end - start))
        preview.show(line, through: end)
        editorContainer.alphaValue = 0
    }

    private func insertDictation(_ speech: String) {
        guard isVisible, panel.isKeyWindow, let editor = field.currentEditor() as? NSTextView,
              let insertion = DictatedQuery.insertion(speech, in: editor.string, replacing: editor.selectedRange()) else { return }
        editor.insertText(insertion, replacementRange: editor.selectedRange())
        Usage.record(.dictation)
    }

    // MARK: Typing

    private func endRecall() {
        guard history.position > 0 || !historyLabel.isHidden else { return }
        history.reset()
        layoutQuery()
    }

    /// Recall is an edit of the query only. Return still goes through the
    /// normal result picker, including skill trust and input validation.
    private func recall(_ input: LauncherHistory.Input, in editor: NSTextView) {
        press.cancel()
        movedSelection = false
        field.stringValue = input.text
        layoutQuery()
        editor.setSelectedRange(input.selection)
        editor.scrollRangeToVisible(input.selection)
        update(query: input.text)
        NSAccessibility.post(element: field, notification: .valueChanged)
    }

    func controlTextDidChange(_ notification: Notification) {
        endRecall()
        press.cancel()
        voice.cancel()
        movedSelection = false
        update(query: field.stringValue)
        list.displayIfNeeded()
        if panel.lastKeyDown > 0 {
            Perf.shared.recordSearch((CACurrentMediaTime() - panel.lastKeyDown) * 1000)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if voice.active {
            if selector == #selector(NSResponder.cancelOperation(_:)) { voice.cancel(); return true }
            if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                if voice.phase == .listening { voice.toggle() }
                return true
            }
        }
        if showsEdit { return textView.hasMarkedText() ? false : editCommand(selector) }
        if showsGrid { return gridCommand(selector) }
        if showsClips { return textView.hasMarkedText() ? false : clipCommand(selector) }
        if textView.hasMarkedText() { return false }
        // Option with an arrow moves a value the field has read: a number up or down, a choice along.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == 126 || event.keyCode == 125,
           event.modifierFlags.intersection([.option, .command, .control]) == .option,
           stepValue(by: (event.keyCode == 126 ? 1 : -1) * (event.modifierFlags.contains(.shift) ? 10 : 1)) {
            return true
        }
        if !voice.active {
            let atTop = results.selection == 0 && results.selectedRow?.suggestion == nil
            switch selector {
            case #selector(NSResponder.moveUp(_:)) where history.position > 0 || (atTop && (showingHome || !field.stringValue.isEmpty)):
                if let input = history.older(from: .init(textView.string, selection: textView.selectedRange())) {
                    recall(input, in: textView)
                    return true
                }
            case #selector(NSResponder.moveDown(_:)):
                if let input = history.newer() {
                    recall(input, in: textView)
                    return true
                }
            default:
                endRecall()
            }
        }
        if selector == #selector(NSResponder.moveRight(_:)), takeOffer() { return true }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            movedSelection = true
            results.moveVertical(by: 1)
            refreshField()
        case #selector(NSResponder.moveUp(_:)):
            movedSelection = true
            results.moveVertical(by: -1)
            refreshField()
        case #selector(NSResponder.moveRight(_:)) where results.isHome:
            results.moveSelection(by: 1)
        case #selector(NSResponder.moveLeft(_:)) where results.isHome:
            results.moveSelection(by: -1)
        // Tab jumps to Ask Claude, wherever the selection is.
        case #selector(NSResponder.insertTab(_:)):
            if case .mention = results.selectedRow?.action { activate(row: results.selection) } else
            // A value on offer is taken. Values already said are stepped through.
            if takeOffer(valuesOnly: true) || selectValue(by: 1) { break } else
            if let ask = askRow { results.select(ask) } else { results.moveSelection(by: 1) }
            refreshField()
        case #selector(NSResponder.insertBacktab(_:)):
            if selectValue(by: -1) { break }
            if askRow != nil { results.select(0) } else { results.moveSelection(by: -1) }
            refreshField()
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            activate(row: results.selection, review: selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
        default:
            return false
        }
        return true
    }

    /// The grid takes all four arrow keys, so the caret stays at the end of
    /// what's typed.
    private func gridCommand(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): grid.move(dx: 0, dy: 1)
        case #selector(NSResponder.moveUp(_:)): grid.move(dx: 0, dy: -1)
        case #selector(NSResponder.moveRight(_:)): grid.move(dx: 1, dy: 0)
        case #selector(NSResponder.moveLeft(_:)): grid.move(dx: -1, dy: 0)
        case #selector(NSResponder.insertTab(_:)): grid.tab(back: false)
        case #selector(NSResponder.insertBacktab(_:)): grid.tab(back: true)
        case #selector(NSResponder.insertNewline(_:)): grid.activate(choosingVersion: false)
        // Option-Return.
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): grid.activate(choosingVersion: true)
        case #selector(NSResponder.cancelOperation(_:)):
            if grid.isChoosingVersion { grid.closeVersions() } else { hide() }
        default:
            return false
        }
        return true
    }

    /// Return uses the edit, or makes another one when something is typed.
    private func editCommand(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): editor.scroll(by: 1)
        case #selector(NSResponder.moveUp(_:)): editor.scroll(by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            let request = field.stringValue.trimmingCharacters(in: .whitespaces)
            if request.isEmpty { finishEdit(replacing: selection?.isEditable == true) } else { edit(request) }
        // Option-Return.
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): finishEdit(replacing: selection?.isEditable != true)
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        case #selector(NSResponder.cancelOperation(_:)):
            endEdit()
            field.stringValue = editedFrom
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: (editedFrom as NSString).length)
            update(query: editedFrom)
        default:
            return false
        }
        return true
    }

    /// Up and down move through what was copied. Left and right stay with the text.
    private func clipCommand(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): clips.move(by: 1)
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)): clips.move(by: -1)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): clips.move(by: ClipboardView.visibleRows)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): clips.move(by: -ClipboardView.visibleRows)
        case #selector(NSResponder.insertNewline(_:)): clips.activate(plain: false)
        // Option-Return.
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): clips.activate(plain: true)
        // Command-Delete. With something typed it clears the field, and holding
        // it down to do that must not run on into the clips.
        case #selector(NSResponder.deleteToBeginningOfLine(_:)) where field.stringValue.isEmpty:
            if NSApp.currentEvent?.type != .keyDown || NSApp.currentEvent?.isARepeat == false, let clip = clips.selectedClip {
                ClipboardStore.shared.remove(clip.id)
            }
        case #selector(NSResponder.cancelOperation(_:)):
            if clips.isPreviewing { clips.closePreview() } else { hide() }
        default:
            return false
        }
        return true
    }

    private func setTerminal(_ on: Bool) {
        guard on != isTerminal else { return }
        isTerminal = on
        field.font = on ? QueryField.terminalFont : QueryField.textFont
        (field.currentEditor() as? NSTextView)?.font = field.font
        setFieldLabel(on ? "Terminal command" : mode.label)
        pixels.show(on)
    }

    /// Marks the "@Skill" at the start of the field once it names a skill.
    /// Shades the parts of the field Quickly has understood: a mentioned
    /// skill, and the values read out of the words.
    private func mark(mention: Int, values: [NSRange]) {
        // Asking the editor for a layoutManager would switch it to the old
        // text system for good and move the text. This is the current one.
        guard let editor = field.currentEditor() as? NSTextView, let layout = editor.textLayoutManager,
              let content = layout.textContentManager else { return }
        let all = content.documentRange
        layout.removeRenderingAttribute(.backgroundColor, for: all)
        layout.removeRenderingAttribute(.foregroundColor, for: all)
        func range(_ place: NSRange) -> NSTextRange? {
            guard place.length > 0, let start = content.location(all.location, offsetBy: place.location),
                  let end = content.location(start, offsetBy: place.length) else { return nil }
            return NSTextRange(location: start, end: end)
        }
        if let range = range(NSRange(location: 0, length: mention)) {
            layout.addRenderingAttribute(.backgroundColor, value: QuicklyStyle.text.withAlphaComponent(0.1), for: range)
            layout.addRenderingAttribute(.foregroundColor, value: QuicklyStyle.highlight, for: range)
        }
        // A selected value shows the selection instead, which the shade would cover.
        let selection = editor.selectedRange
        for range in values.filter({ selection.length == 0 || NSIntersectionRange($0, selection).length == 0 }).compactMap(range) {
            layout.addRenderingAttribute(.backgroundColor, value: QuicklyStyle.text.withAlphaComponent(0.1), for: range)
        }
    }

    // MARK: What the field says back

    private enum Offer {
        /// The rest of the selected row's name: → takes it.
        case finish(String)
        /// A calculation's answer. Nothing to take.
        case answer(String)
        /// A value the selected skill is missing: ⇥ or → takes it.
        case value(String)
    }

    private let ghost = QueryGhost()
    private var offer: Offer?
    /// True while the rows are ones the field can say something about.
    private var senses = false
    private var mentionLength = 0
    /// The selected skill row's values, placed in the field.
    private var values: (manifest: SkillManifest, said: LauncherRow.Said, offset: Int, id: String)?

    private var caretIsAtEnd: Bool {
        guard let editor = field.currentEditor() else { return true }
        return editor.selectedRange == NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    /// "at 4:12 PM" for a skill that acts after the time the words give.
    private func skillDetail(_ manifest: SkillManifest, _ inline: InlineMatch?, otherwise: String) -> String {
        // Say so before Return is pressed, not only on the card.
        if selection != nil, manifest.selectionField != nil { return "Uses selected text" }
        guard let inline, let seconds = manifest.countdownSeconds(for: inline.arguments), seconds > 0 else { return otherwise }
        let then = Date().addingTimeInterval(TimeInterval(seconds))
        let calendar = Calendar.current
        if calendar.isDateInToday(then) { return "at " + Self.clock.string(from: then) }
        return calendar.isDateInTomorrow(then) ? "at " + Self.clock.string(from: then) + " tomorrow" : otherwise
    }

    /// Works out what to draw in the field for the selected row. Reads
    /// only what's in memory.
    private func refreshField() {
        let query = field.stringValue
        offer = nil
        values = nil
        var shaded: [NSRange] = []
        if senses, mode == .launcher, !showsGrid, !voice.active, let row = results.selectedRow,
           field.currentEditor().map({ !(($0 as? NSTextView)?.hasMarkedText() ?? false) }) ?? true {
            let typed = query as NSString
            if let said = row.said, let id = row.skillID, let skill = SkillCenter.shared.skills.first(where: { $0.id == id }) {
                let offset = said.request.isEmpty ? typed.length : typed.range(of: said.request, options: .backwards).location
                if offset != NSNotFound {
                    shaded = said.spans.map { NSRange(location: $0.location + offset, length: $0.length) }
                    values = (skill.manifest, said, offset, id)
                    if caretIsAtEnd, let suggestion = row.suggestion {
                        offer = .value(suggestion.suffix(after: typed.substring(from: offset)))
                    } else if caretIsAtEnd, said.completion == nil {
                        let lastRun = SkillCenter.shared.history.first { $0.skillID == id }?.arguments ?? [:]
                        if let text = skill.manifest.amountOffer(for: typed.substring(from: offset), stated: row.arguments ?? [:],
                                                                 lastRun: lastRun, topicRequired: said.topicRequired) {
                            offer = .value(text)
                        }
                    }
                }
            }
            if offer == nil, caretIsAtEnd {
                switch row.action {
                case .open, .command, .skill, .mac, .clipboard:
                    if row.arguments?.isEmpty ?? true, let rest = FieldSense.completion(of: query, with: row.title) { offer = .finish(rest) }
                case .copy:
                    if Calculator.answer(for: query) != nil { offer = .answer((query.hasSuffix(" ") ? "" : " ") + "= " + row.title) }
                default:
                    break
                }
            }
        }
        mark(mention: mentionLength, values: shaded)
        switch offer {
        case .finish(let text), .answer(let text): ghost.show(text, after: query, in: field.currentEditor() as? NSTextView)
        case .value(let text): ghost.show(text, after: query, key: results.selectedRow?.suggestion == nil ? "⇥" : "", in: field.currentEditor() as? NSTextView)
        case nil: ghost.clear()
        }
    }

    /// Puts what the field is offering into the field.
    private func takeOffer(valuesOnly: Bool = false) -> Bool {
        guard caretIsAtEnd else { return false }
        // A long skill title can leave no room for grey text. The selected
        // suggestion is still visible in the list and Tab always takes it.
        if let suggestion = results.selectedRow?.suggestion, case .value = offer {
            return accept(suggestion)
        }
        guard ghost.isShowing else { return false }
        let text: String
        switch offer {
        case .value(let addition): text = field.stringValue + addition
        case .finish(let rest) where !valuesOnly: text = field.stringValue + rest
        default: return false
        }
        retype(text, selecting: nil)
        return true
    }

    /// Changes the field as if it had been typed, keeping the selected skill selected.
    private func retype(_ text: String, selecting range: NSRange?) {
        let id = results.selectedRow?.skillID
        endRecall()
        field.stringValue = text
        field.currentEditor()?.selectedRange = range ?? NSRange(location: (text as NSString).length, length: 0)
        movedSelection = false
        update(query: text)
        if let id, let index = results.rows.firstIndex(where: { $0.skillID == id }), index != results.selection {
            results.select(index)
            refreshField()
        }
    }

    /// Selects the next value in the field, so typing replaces it. After the last one the caret goes back to the end.
    private func selectValue(by delta: Int) -> Bool {
        guard let values, !values.said.spans.isEmpty, let editor = field.currentEditor() else { return false }
        let places = values.said.spans.map { NSRange(location: $0.location + values.offset, length: $0.length) }
        let current = places.firstIndex(of: editor.selectedRange)
        let next = current.map { $0 + delta } ?? (delta > 0 ? 0 : places.count - 1)
        editor.selectedRange = places.indices.contains(next) ? places[next] : NSRange(location: (field.stringValue as NSString).length, length: 0)
        return true
    }

    /// Moves the value the caret is in, or the last one said: a number up or down, a choice to the next one.
    private func stepValue(by delta: Int) -> Bool {
        guard let values, !values.said.spans.isEmpty else { return false }
        let selection = field.currentEditor()?.selectedRange ?? NSRange(location: NSNotFound, length: 0)
        let spans = values.said.spans
        let span = spans.first {
            selection.location >= $0.location + values.offset && NSMaxRange(selection) <= $0.location + $0.length + values.offset
        } ?? spans[spans.count - 1]
        let wasSelected = selection == NSRange(location: span.location + values.offset, length: span.length)
        let change: (request: String, span: InlineSpan)?
        if let completion = values.said.completion {
            change = completion.step(values.said.request, span: span, by: delta)
        } else {
            change = values.manifest.step(values.said.request, span, by: delta, topicRequired: values.said.topicRequired)
        }
        guard let moved = change else { return true }
        let typed = field.stringValue as NSString
        let text = typed.replacingCharacters(in: NSRange(location: values.offset, length: (values.said.request as NSString).length), with: moved.request)
        let place = NSRange(location: moved.span.location + values.offset, length: moved.span.length)
        retype(text, selecting: wasSelected ? place : NSRange(location: caretIsAtEnd ? (text as NSString).length : NSMaxRange(place), length: 0))
        return true
    }

    func debugField(_ key: String) {
        switch key {
        case "tab", "right", "next", "previous":
            guard let editor = field.currentEditor() as? NSTextView else { return }
            let selector = switch key {
            case "tab": #selector(NSResponder.insertTab(_:))
            case "right": #selector(NSResponder.moveRight(_:))
            case "next": #selector(NSResponder.moveDown(_:))
            default: #selector(NSResponder.moveUp(_:))
            }
            _ = control(field, textView: editor, doCommandBy: selector)
        case "up": _ = stepValue(by: 1)
        case "down": _ = stepValue(by: -1)
        default: break
        }
        results.displayIfNeeded()
    }

    /// File search is its own place: "/" and a name. Results arrive a
    /// moment after typing stops.
    private func fileRows(_ text: String) -> [LauncherRow] {
        guard text.count >= 3 else {
            files.stop()
            return [LauncherRow(icon: .symbol("folder"), title: "Type three letters or more of a file’s name", action: .note)]
        }
        files.search(text)
        let found = files.hits(for: text)
        IconCache.shared.warm(found.map(\.path))
        var rows = found.map {
            LauncherRow(icon: .file($0.path), title: $0.name, detail: $0.place.shortenedInTheMiddle(to: 40), action: .file($0.path))
        }
        if found.isEmpty {
            rows.append(LauncherRow(icon: .symbol("folder"), title: files.isSearching ? "Searching files…" : "No files with “\(text)” in the name", action: .note))
        }
        rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: "Search with Spotlight", detail: "Finder", action: .spotlight(text)))
        return rows
    }

    private func mentionRows(_ mention: SkillMention) -> [LauncherRow] {
        let skills = SkillCenter.shared.skills
        switch mention {
        case .picking(let text):
            let found = SkillMention.filter(skills, by: text) { $0.manifest.title }.prefix(Self.maxRows)
            if found.isEmpty {
                return [LauncherRow(icon: .symbol("at"), title: skills.isEmpty ? "No skills to mention yet" : "No skill called “\(text)”", action: .note)]
            }
            return found.map { LauncherRow(icon: .symbol($0.manifest.isPanel ? "macwindow" : "bolt.fill"), title: $0.manifest.title, detail: "⇥ mentions", action: .mention($0.id)) }
        case .named(let id, let rest, _):
            guard let skill = skills.first(where: { $0.id == id }) else { return [] }
            let title = skill.manifest.title
            let center = SkillCenter.shared
            let completion = MentionCompletion(skill.manifest, known: center.knownValues[id] ?? [:])
            let inline = completion.match(rest)
            let last = center.history.first { $0.skillID == id }?.arguments ?? [:]
            // Reserve one row of height for the keyboard hints.
            let offers = completion.suggestions(for: rest, match: inline, lastRun: last, limit: Self.maxRows - 1)
            let said = LauncherRow.Said(request: rest, topicRequired: false, spans: inline?.spans ?? [], completion: completion)
            let partial = !rest.isEmpty && inline == nil && (!offers.isEmpty || completion.isAmbiguous(rest))
            let action: LauncherRow.Action = partial ? .reviewChoice(id) : .skill(id)
            if !offers.isEmpty {
                var hint = partial ? "Review request" : rest.isEmpty ? "Open skill" : "Open"
                if !partial, let defaultValue = offers.first(where: \.isDefault) {
                    hint += " · " + defaultValue.title
                }
                return offers.map { option in
                    LauncherRow(icon: .symbol(option.symbol), title: option.title, detail: option.detail, action: action,
                                arguments: inline?.arguments ?? [:], said: said, suggestion: option, mentionHint: hint)
                }
            }
            guard !rest.isEmpty else {
                return [LauncherRow(icon: .symbol("bolt.fill"), title: title, detail: "Say what to do, or ↩ to open",
                                    action: .skill(id), arguments: [:], said: said)]
            }
            var rows: [LauncherRow] = []
            if let inline {
                return [LauncherRow(icon: .symbol("bolt.fill"), title: inline.summary, detail: skillDetail(skill.manifest, inline, otherwise: ""),
                                    action: .skill(id), arguments: inline.arguments, said: said, mentionHint: "Open")]
            }
            if partial {
                rows.append(LauncherRow(icon: .symbol("list.bullet"), title: "Review inputs for " + title, detail: "Ambiguous name", action: action))
            } else {
                let review = completion.hasNames
                rows.append(LauncherRow(icon: .symbol("bolt.fill"), title: title + ": " + rest, detail: review ? "Review request" : "Run",
                                        action: .mentionRun(id, rest, review: review)))
            }
            rows.append(LauncherRow(icon: .symbol("sparkles"), title: "Change " + title, detail: "⌘↩", action: .mentionChange(id, rest)))
            return rows
        }
    }

    /// A click, accessibility press or numbered shortcut chooses the visible
    /// value. Return always submits just what has been typed or accepted.
    private func pickRow(_ index: Int) {
        if showsEdit { return }
        if showsClips {
            if !voice.active, clips.clips.indices.contains(index) { paste(clips.clips[index], plain: false) }
            return
        }
        guard !voice.active, results.rows.indices.contains(index) else { return }
        if let suggestion = results.rows[index].suggestion {
            _ = accept(suggestion)
        } else {
            activate(row: index)
        }
    }

    private func accept(_ suggestion: MentionCompletion.Suggestion) -> Bool {
        guard mentionLength > 0, let id = results.selectedRow?.skillID else { return false }
        let title = (field.stringValue as NSString).substring(to: mentionLength)
        let text = title + " " + suggestion.request + (suggestion.isName ? " " : "")
        let skills = SkillCenter.shared.skills.map { ($0.id, $0.manifest.title) }
        guard case .named(id, _, _) = SkillMention(query: text, skills: skills) else { return false }
        retype(text, selecting: nil)
        return true
    }

    /// Runs a mentioned skill with whatever the words after it say.
    private func run(mentioned id: String, with rest: String, review: Bool) {
        let center = SkillCenter.shared
        guard let skill = center.skills.first(where: { $0.id == id }) else { return }
        let selected = selection?.text
        showNote("Reading that for " + skill.manifest.title + "…", staysFor: 30)
        Task {
            guard case .reuse(_, let arguments, let missing, let confidence) = await center.read(rest, for: skill) else { return }
            if panel.isVisible && field.stringValue.isEmpty { hideNow() }
            var runsByItself = false
            if !review, center.isTrusted(skill), confidence >= 0.9 {
                runsByItself = center.runIfTrusted(skill, arguments: arguments, confidence: confidence)
            }
            if !runsByItself { ReviewWindowController.shared.show(skill: skill, arguments: arguments, missing: missing, selection: selected) }
        }
    }

    /// Both ways to run a command are always there. The one that suits it
    /// is selected.
    private func terminalRows(_ command: TerminalCommand) -> [LauncherRow] {
        let app = TerminalStore.shared.current
        guard !command.text.isEmpty else {
            return [LauncherRow(icon: .symbol("terminal"), title: "Type a command to run", detail: app.name, action: .note)]
        }
        return [
            LauncherRow(icon: .symbol("play.fill"), title: "Run Command", detail: "Shows the result", action: .run(command.text)),
            LauncherRow(icon: app.path.map { .file($0) } ?? .symbol("terminal"), title: "Open in " + app.name, detail: "⌘↩", action: .terminal(command.text)),
        ]
    }

    private func setHome(_ visible: Bool) {
        let showButton = visible && !voice.active
        guard visible != showingHome || homeButton.isHidden == showButton else { return }
        showingHome = visible
        updateVoiceButton()
    }

    private func update(query: String) {
        prompt.isHidden = !query.isEmpty
        senses = false
        usesMenus = false
        usesWindows = false
        mentionLength = 0
        defer { refreshField() }
        // While an edit is showing, what's typed is the next change to make.
        if showsEdit { return editor.typing = !query.trimmingCharacters(in: .whitespaces).isEmpty }
        var rows: [LauncherRow] = []
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if let id = watching, mode == .launcher {
            // Typing is a new search, unless the build is waiting on an answer: then it's the answer.
            if trimmed.isEmpty || SkillCenter.shared.job(id)?.state == .asking {
                setTerminal(false)
                showBuild(answer: trimmed)
                return
            }
            watching = nil
            prompt.text = QueryField.placeholder(emptyLabel)
        }
        setHome(mode == .launcher && trimmed.isEmpty)
        let terminal = mode == .launcher ? TerminalCommand(query: query) : nil
        setTerminal(terminal != nil)
        if mode == .clipboard {
            showClips(matching: trimmed)
            return
        }
        if mode == .emoji || trimmed.hasPrefix(":") {
            showEmoji(matching: mode == .emoji ? trimmed : String(trimmed.dropFirst()))
            return
        }
        showsGrid = false
        showsClips = false
        var selected = 0
        missCandidate = nil
        let skills = SkillCenter.shared
        let mention = mode == .launcher && terminal == nil
            ? SkillMention(query: query, skills: skills.skills.map { ($0.id, $0.manifest.title) }) : nil
        if case .named(_, _, let length) = mention { mentionLength = length }
        if mode == .launcher, terminal == nil, mention == nil, trimmed.hasPrefix("/") {
            rows = fileRows(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
        } else if mode == .launcher, terminal == nil, mention == nil, let wanted = CalculationHistory.wanted(trimmed) {
            files.stop()
            rows = calculationRows(wanted)
        } else if mode == .launcher, terminal == nil, mention == nil, let wanted = OpenWindow.query(trimmed) {
            files.stop()
            rows = windowRows(wanted)
        } else if mode == .launcher, terminal == nil, mention == nil, trimmed.hasPrefix(">") {
            files.stop()
            rows = menuRows(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
        } else if let mention {
            files.stop()
            senses = true
            rows = mentionRows(mention)
        } else if let terminal {
            files.stop()
            rows = terminalRows(terminal)
            if terminal.needsTerminal { selected = 1 }
        } else if trimmed.isEmpty {
            files.stop()
            // Nothing typed: what's waiting for a look, and what's running.
            for job in skills.waiting.prefix(4) {
                rows.append(LauncherRow(icon: .symbol("sparkles"), title: "Review: " + (job.title ?? job.request),
                                        detail: "Waiting for you", action: .review(job.id)))
            }
            for job in skills.jobs.filter({ $0.state == .asking }).prefix(2) {
                rows.append(LauncherRow(icon: .symbol("questionmark.bubble"), title: job.question?.text ?? job.request,
                                        detail: "Claude is asking", action: .watchBuild(job.id)))
            }
            for run in skills.running.prefix(3) {
                rows.append(LauncherRow(icon: .symbol("timer"), title: run.summary,
                                        detail: (run.countdown.map { $0 + " left, " } ?? "Running, ") + "↩ cancels", action: .cancelRun(run.id)))
            }
            for command in CommandCenter.shared.running.prefix(3) {
                rows.append(LauncherRow(icon: .symbol("terminal"), title: command.text, detail: "Running, ↩ stops", action: .stopCommand(command.id)))
            }
            if let awake = MacControl.shared.awakeRow { rows.append(awake) }
            rows += HomeStore.shared.rows(catalog: catalog, skills: skills.skills)
            if isVisible {
                for row in rows {
                    if case .widget(let id) = row.action {
                        Task { @MainActor [weak self] in
                            guard let self, isVisible, showingHome else { return }
                            SkillWidgets.shared.refresh(id)
                        }
                    }
                }
            }
        } else if ["new skill", "create skill", "new panel"].contains(trimmed.lowercased()) {
            files.stop()
            rows.append(LauncherRow(icon: .symbol("rectangle.badge.plus"), title: "New Skill…", detail: "Panel editor", action: .compose("")))
        } else if ["activity", "skill activity", "builds", "quickly activity"].contains(trimmed.lowercased()) {
            files.stop()
            for job in skills.building.prefix(4) {
                rows.append(LauncherRow(icon: .symbol("waveform.path.ecg"), title: job.request.shortened(to: 48),
                                        detail: "Watch build", action: .activity(job.id)))
            }
            rows.append(LauncherRow(icon: .symbol("clock"), title: "Activity", detail: "Builds and runs", action: .activity(nil)))
            for hit in catalog.search(trimmed, limit: Self.maxRows - rows.count - 1) {
                rows.append(LauncherRow(icon: hit.item.rowIcon,
                                        title: hit.item.title, matches: hit.titleMatches, isRunning: catalog.isRunning(hit.item), action: .open(hit.item)))
            }
            rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: "Search with Spotlight",
                                    detail: "Files", action: .spotlight(trimmed)))
        } else if let agenda = AgendaRequest(trimmed), AliasStore.shared.aliases.resolve(trimmed) == nil {
            files.stop()
            rows = AgendaStore.shared.rows(for: agenda, limit: 5)
            for (skill, _) in skills.matches(for: trimmed, limit: 1) {
                rows.append(LauncherRow(icon: .symbol("bolt.fill"), title: skill.manifest.title, detail: "Skill", action: .skill(skill.id)))
            }
            for hit in catalog.search(trimmed, limit: Self.maxRows - rows.count - 1) {
                rows.append(LauncherRow(icon: hit.item.rowIcon,
                                        title: hit.item.title, matches: hit.titleMatches, isRunning: catalog.isRunning(hit.item), action: .open(hit.item)))
            }
            rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: "Search with Spotlight",
                                    detail: "Files", action: .spotlight(trimmed)))
        } else if ["doctor", "health", "health check", "quickly doctor"].contains(trimmed.lowercased()) {
            files.stop()
            rows.append(LauncherRow(icon: .symbol("stethoscope"), title: "Health Check", detail: "Permissions and Claude Code", action: .health))
            for hit in catalog.search(trimmed, limit: 4) {
                rows.append(LauncherRow(icon: hit.item.rowIcon,
                                        title: hit.item.title, matches: hit.titleMatches, isRunning: catalog.isRunning(hit.item), action: .open(hit.item)))
            }
            rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: "Search with Spotlight",
                                    detail: "Files", action: .spotlight(trimmed)))
        } else if ["usage", "stats", "statistics", "usage report", "quickly usage"].contains(trimmed.lowercased()) {
            files.stop()
            rows.append(LauncherRow(icon: .symbol("chart.bar"), title: "Usage", detail: "Monthly and yearly reports", action: .usage))
            for hit in catalog.search(trimmed, limit: 4) {
                rows.append(LauncherRow(icon: hit.item.rowIcon,
                                        title: hit.item.title, matches: hit.titleMatches, isRunning: catalog.isRunning(hit.item), action: .open(hit.item)))
            }
            rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: "Search with Spotlight",
                                    detail: "Files", action: .spotlight(trimmed)))
        } else if ["api", "apis", "connections", "connect api", "api connections"].contains(trimmed.lowercased())
                    || trimmed.lowercased().hasPrefix("api ") {
            files.stop()
            let text = trimmed.lowercased().hasPrefix("api ") && trimmed.lowercased() != "api connections" ? String(trimmed.dropFirst(4)) : ""
            let browse = text.isEmpty || Connections.shared.services.contains { $0.isLabel(text) }
            let title = browse ? "API Connections" : text.hasPrefix("https://") ? "Add API" : "Use connected APIs"
            rows.append(LauncherRow(icon: .symbol("link"), title: title, detail: "Connections", action: .connections(text)))
            rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: "Search with Spotlight",
                                    detail: "Files", action: .spotlight(trimmed)))
        } else if let request = ThemeRequest.prompt(for: trimmed) {
            files.stop()
            let title = request.isEmpty ? "Customize Quickly" : "Preview a Quickly theme"
            let local = request.isEmpty || ThemeStore.shared.library.named(request) != nil
            rows.append(LauncherRow(icon: .symbol("paintpalette"), title: title,
                                    detail: local ? "Themes" : "Design with Claude", action: .theme(request)))
            rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: "Search with Spotlight",
                                    detail: "Files", action: .spotlight(trimmed)))
        } else {
            senses = true
            let command = LauncherCommand(query: trimmed)
            if let command {
                rows.append(LauncherRow(icon: .symbol(command.symbol), title: command.rawValue,
                                        detail: "Quickly", action: .command(command)))
            }
            let word = trimmed.lowercased()
            // Only offered while something is selected, so most searches never see it.
            let editRow = selection.map { selected in
                LauncherRow(icon: .symbol("character.cursor.ibeam"), title: "Edit “" + selected.preview + "”", detail: "Selected text", action: .editText(trimmed))
            }
            var asksForEdit = editRow != nil && TextEdit.isClear(trimmed)
            let clipboardRow = LauncherRow(icon: .symbol("doc.on.clipboard"), title: "Clipboard History", detail: "Quickly", action: .clipboard)
            let asksForClips = ClipboardStore.shared.enabled && word.count >= 3
                && ("clipboard history".hasPrefix(word) || ["paste", "pasteboard", "copied"].contains(word))
            // Four letters of it is asking for it by name.
            let clipsFirst = asksForClips && word.count >= 4 && word.hasPrefix("clip")
            if clipsFirst { rows.append(clipboardRow) }
            if CalculationHistory.isOffered(for: trimmed), !CalculationStore.shared.history.entries.isEmpty {
                rows.append(LauncherRow(icon: .symbol("clock.arrow.circlepath"), title: "Calculation History", detail: "Quickly", action: .typeText("calc history ")))
            }
            var isAnswered = false
            if let answer = Calculator.answer(for: trimmed) ?? TimeAnswer.answer(for: trimmed) {
                isAnswered = true
                rows.append(LauncherRow(icon: .symbol("equal.circle.fill"), title: answer.display,
                                        detail: "Copy", action: .copy(answer.copyable)))
            } else if let request = CurrencyRequest(trimmed) {
                isAnswered = true
                rows.append(CurrencyStore.shared.row(for: request))
            }
            let connections = Connections.shared
            let matches = connections.matching(trimmed)
            let question = APIQuestion.wantsText(trimmed)
            let browse = matches.contains { $0.isLabel(trimmed) }
            let offerConnections = !browse && !connections.services.isEmpty && (question || !matches.isEmpty)
            // An alias is a promise: its row comes first, whatever else matches.
            var aliased: String?
            var aliasRow: Int?
            if let (target, rest) = AliasStore.shared.aliases.resolve(trimmed) {
                if target.hasPrefix("skill:"), let skill = skills.skills.first(where: { "skill:" + $0.id == target }) {
                    let inline = rest.isEmpty ? nil : skill.manifest.inlineMatch(for: rest, topicRequired: false)
                    if rest.isEmpty || inline != nil {
                        aliased = target
                        aliasRow = rows.count
                        rows.append(LauncherRow(icon: .symbol("bolt.fill"), title: inline?.summary ?? skill.manifest.title,
                                                detail: skillDetail(skill.manifest, inline, otherwise: "Alias"),
                                                action: .skill(skill.id), arguments: inline?.arguments ?? [:],
                                                said: .init(request: rest, topicRequired: false, spans: inline?.spans ?? [])))
                    }
                } else if rest.isEmpty, let item = catalog.index.item(id: target) {
                    aliased = target
                    aliasRow = rows.count
                    rows.append(LauncherRow(icon: item.rowIcon, title: item.title,
                                            detail: "Alias", isRunning: catalog.isRunning(item), action: .open(item)))
                }
            }
            if aliasRow == nil, trimmed.contains(" "), let (fallback, rest) = Fallback.keyworded(trimmed, in: FallbackStore.shared.list),
               let url = fallback.url(for: rest) {
                aliasRow = rows.count
                rows.append(LauncherRow(icon: .symbol("globe"), title: fallback.title + ": " + rest, detail: "Web", action: .website(url)))
            }
            // An address says where it wants to go.
            if aliasRow == nil, command == nil, !isAnswered, let address = WebAddress(trimmed) {
                aliasRow = rows.count
                rows.append(LauncherRow(icon: .symbol("globe"), title: "Open " + address.display, detail: "Web", action: .website(address.url)))
            }
            let saved = skills.matches(for: trimmed, limit: 2).filter { "skill:" + $0.skill.id != aliased }
            // A skill made for selected text, asked for by name, beats a one-off edit: "translate" may be yours.
            if asksForEdit, let skill = saved.first?.skill.manifest, skill.selectionField != nil, skill.directArguments(for: trimmed, selected: true) != nil {
                asksForEdit = false
            }
            // Your own skill comes before the built-in way when it understood the words, not when it only shares one.
            // "restart" on its own is still Quickly's. The Mac's is the next row down.
            let builtIn = !isAnswered && aliasRow == nil
                ? MacCommand.matches(trimmed, running: trimmed.contains(" ") ? catalog.runningNames : []) : []
            let macIsPick = command == nil && builtIn.first?.isExact == true && saved.allSatisfy { $0.inline == nil }
            func addBuiltIn() {
                for match in builtIn {
                    rows.append(LauncherRow(icon: .symbol(match.command.symbol), title: match.command.title, detail: "Mac", action: .mac(match.command)))
                }
            }
            let typedWords = words(in: trimmed)
            var commands: [MenuCommand] = []
            if mode == .launcher, trimmed.count >= 2 {
                usesMenus = true
                menus.prepare()
                if trimmed.count >= 3 { commands = MenuCommand.search(trimmed, in: menus.commands, limit: 4) }
            }
            // Beside other results a menu gets a row or two. On its own it gets four.
            let beside = min(commands.count, typedWords >= 2 ? 2 : 1)
            let reserve = (offerConnections ? 1 : 0) + builtIn.count + (editRow == nil ? 0 : 1) + beside
            let hits = catalog.search(trimmed, limit: max(0, Self.maxRows - rows.count - 3 - saved.count - reserve))
                .filter { $0.item.id != aliased }
            let macRow = rows.count
            if macIsPick { addBuiltIn() }
            for hit in hits {
                rows.append(LauncherRow(icon: hit.item.rowIcon,
                                        title: hit.item.title, matches: hit.titleMatches,
                                        detail: hit.item.rowDetail,
                                        isRunning: catalog.isRunning(hit.item), action: .open(hit.item)))
            }
            let firstSkill = rows.count
            for (skill, inline) in saved {
                rows.append(LauncherRow(icon: .symbol("bolt.fill"), title: inline?.summary ?? skill.manifest.title,
                                        detail: skillDetail(skill.manifest, inline, otherwise: "Skill"),
                                        action: .skill(skill.id), arguments: inline?.arguments,
                                        said: .init(request: trimmed, spans: inline?.spans ?? [])))
            }
            if !macIsPick { addBuiltIn() }
            let menuRow = rows.count
            let menuIsAlone = hits.isEmpty && saved.isEmpty && builtIn.isEmpty && !question && !asksForClips
            commands = Array(commands.prefix(menuIsAlone ? 4 : beside))
            rows += commands.map(row(for:))
            if asksForClips, !clipsFirst { rows.append(clipboardRow) }
            if "skills".hasPrefix(trimmed.lowercased()), trimmed.count >= 3 {
                rows.append(LauncherRow(icon: .symbol("bolt.horizontal.fill"), title: "Skills", detail: "Browse and edit", action: .skills))
            }
            // Files stay out of these results. One row goes into them.
            files.stop()
            let found: [FileHit] = []
            let filesRow = LauncherRow(icon: .symbol("folder"), title: "Search Files", detail: "/", action: .files(trimmed))
            let nothingHere = hits.isEmpty && saved.isEmpty && found.isEmpty && aliasRow == nil && command == nil && !isAnswered && builtIn.isEmpty && !asksForClips && commands.isEmpty
            // "g" on its own searches for what's selected.
            if let selection, words(in: trimmed) == 1, let url = FallbackStore.shared.active.first(where: { $0.keyword.lowercased() == word })
                .flatMap({ site in site.url(for: selection.searchText).map { (site.title, $0) } }) {
                rows.append(LauncherRow(icon: .symbol("globe"), title: url.0 + ": " + selection.preview, detail: "Selected text", action: .website(url.1)))
            }
            if nothingHere, !asksForEdit {
                // Nothing on this Mac answers to it: offer the other places to look, in the user's order.
                missCandidate = trimmed
                for fallback in FallbackStore.shared.active.prefix(max(1, Self.maxRows - rows.count - 1 - reserve)) {
                    if fallback.kind == .spotlight {
                        rows.append(LauncherRow(icon: .symbol("magnifyingglass"), title: fallback.title, detail: "Files", action: .spotlight(trimmed)))
                    } else if let url = fallback.url(for: trimmed) {
                        rows.append(LauncherRow(icon: .symbol("globe"), title: fallback.title, detail: "Web", action: .website(url)))
                    }
                }
            }
            if !isAnswered { rows.append(filesRow) }
            if offerConnections {
                rows.append(LauncherRow(icon: .symbol("link"), title: "Use connected APIs", detail: "Connections", action: .connections(trimmed)))
            }
            if let editRow { rows.append(editRow) }
            let serviceNames = matches.map(\.name).joined(separator: " + ")
            let title = matches.isEmpty ? "Ask Claude" : (question ? "Get an answer from " : "Use ") + serviceNames
            if browse {
                rows.append(LauncherRow(icon: .symbol("link"), title: "View " + serviceNames, detail: "Connections", action: .connections(trimmed)))
            } else {
                rows.append(LauncherRow(icon: .symbol(matches.isEmpty ? "sparkles" : "link"), title: title, detail: "⌘↩", action: .ask(trimmed)))
            }
            // A sentence is a request, not an app's name. So is anything no app matches.
            let words = typedWords
            // A lone word like "format" may be the start of an app's name.
            if asksForEdit, aliasRow == nil, command == nil, !isAnswered, !macIsPick, saved.first?.inline == nil, words >= 2 || hits.isEmpty {
                if let index = rows.firstIndex(where: { if case .editText = $0.action { true } else { false } }) {
                    rows.insert(rows.remove(at: index), at: 0)
                }
            } else if clipsFirst || (asksForClips && hits.isEmpty && saved.isEmpty) {
                selected = rows.firstIndex { if case .clipboard = $0.action { true } else { false } } ?? 0
            } else if macIsPick {
                selected = macRow
            } else if let first = commands.first, command == nil, !isAnswered, saved.first?.inline == nil, menuIsAlone || first.isNamed(trimmed) {
                selected = menuRow
            } else if command == nil, !isAnswered, words >= 3 || (question && !matches.isEmpty)
                        || (hits.isEmpty && saved.isEmpty && found.isEmpty && builtIn.isEmpty) {
                selected = saved.isEmpty || question || !matches.isEmpty ? rows.count - 1 : firstSkill
                // A request is being typed: have the on-device model loaded
                // by the time Return is pressed.
                if !skills.skills.isEmpty, CACurrentMediaTime() - lastRouterWarm > 60 {
                    lastRouterWarm = CACurrentMediaTime()
                    DispatchQueue.global(qos: .utility).async { AppleRouterModel.prewarm() }
                }
            } else if saved.first?.inline != nil, !question {
                // "volume 30" says what it wants. The row that understood it is the pick.
                selected = firstSkill
            }
            // Keep Ask available for arbitrary custom builds. Never displace
            // a saved match, alias, app, or explicit local command.
            if trimmed.count >= 5, !browse, command == nil, !isAnswered, aliasRow == nil, !macIsPick,
               let kind = PanelDraft.suggestion(for: trimmed) {
                let row = LauncherRow(icon: .symbol("rectangle.badge.plus"),
                                      title: "Create a " + kind.rawValue + " panel…", detail: "Edit & preview",
                                      action: .compose(trimmed))
                let index = rows.count - 1
                rows.insert(row, at: index)
                let explicitView = trimmed.lowercased().contains(/\b(widget|panel|chart|graph|create|build|make)\b/)
                let preferEditor = saved.isEmpty && words >= 3 && (explicitView || skills.skills.isEmpty)
                if selected == index && !preferEditor { selected += 1 }
            }
            if let aliasRow { selected = aliasRow }
            // A request Quickly would hand to Claude is a miss too, if it's then abandoned.
            if rows.indices.contains(selected), case .ask = rows[selected].action, trimmed.split(separator: " ").count >= 2 {
                missCandidate = trimmed
            }
        }
        // When file rows arrive under a selection the user made, it stays on the row they chose.
        if let kept = keptSelection, let index = rows.firstIndex(where: {
            if let id = kept.homeKey { return $0.homeKey == id }
            return $0.title == kept.title && $0.detail == kept.detail
        }) { selected = index }
        results.show(rows, selecting: selected)
        layoutContent(listHeight: min(results.contentHeight, ResultsView.height(for: Self.maxRows)))
        results.revealSelection()
    }

    private let files = FileSearch()
    /// What's typed, while nothing on this Mac matches it.
    private var missCandidate: String?
    /// The build the launcher is following, after Ask Claude. Hiding the
    /// launcher lets go of it, and the build carries on in the background.
    private var watching: String?
    /// The build being watched, while it's still going, for the light when it's done.
    private var watchedBuilding: String?
    private var keptSelection: LauncherRow?
    /// True once the arrow keys have moved the selection for this text.
    private var movedSelection = false

    private func agendaArrived() { refill { AgendaRequest($0) != nil } }
    private func ratesArrived() { refill { CurrencyRequest($0) != nil } }

    /// Makes the rows again when something they were waiting for is in, if the field still asks for it.
    private func refill(if wanted: (String) -> Bool) {
        guard isVisible, !showsGrid, mode == .launcher, watching == nil,
              wanted(field.stringValue.trimmingCharacters(in: .whitespaces)) else { return }
        keptSelection = movedSelection ? results.selectedRow : nil
        update(query: field.stringValue)
        keptSelection = nil
    }

    private func filesArrived() {
        guard panel.isVisible, !showsGrid, mode == .launcher else { return }
        let typed = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard typed.hasPrefix("/"), typed.dropFirst().trimmingCharacters(in: .whitespaces) == files.text else { return }
        keptSelection = movedSelection ? results.selectedRow : nil
        update(query: field.stringValue)
        keptSelection = nil
    }

    private var askRow: Int? {
        results.rows.firstIndex { if case .ask = $0.action { true } else { false } }
    }

    /// Hands what's typed to Claude, from any row.
    private func ask() {
        guard !voice.active, !showsGrid, !showsClips, !showsEdit else { return }
        // On a file, Command-Return shows it in Finder.
        if case .file(let path) = results.selectedRow?.action {
            history.submit(field.stringValue)
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            hideNow()
            return
        }
        if isTerminal, let row = results.rows.first(where: { if case .terminal = $0.action { true } else { false } }) {
            return activate(row, query: field.stringValue)
        }
        if let row = results.selectedRow, row.mentionHint != nil, let id = row.skillID, let rest = row.said?.request, !rest.isEmpty {
            return activate(LauncherRow(icon: .symbol("sparkles"), title: row.title, action: .mentionChange(id, rest)), query: field.stringValue)
        }
        if let row = results.rows.first(where: { if case .mentionChange = $0.action { true } else { false } }) {
            return activate(row, query: field.stringValue)
        }
        if case .command = results.selectedRow?.action { return activate(row: results.selection) }
        if case .connections = results.selectedRow?.action { return activate(row: results.selection) }
        if case .theme = results.selectedRow?.action { return activate(row: results.selection) }
        guard let row = askRow else { return }
        activate(row: row)
    }

    private func showEmoji(matching words: String) {
        if words.isEmpty {
            grid.browse(emoji.browse())
        } else {
            grid.show(emoji.lookUp(words, afterColon: mode == .launcher), query: words)
        }
        if !showsGrid {
            showsGrid = true
            showsClips = false
            results.show([])
            grid.pickLabel = Paster.isAllowed ? "Paste" : "Copy"
        }
        layoutContent(listHeight: EmojiGridView.height)
    }

    private func showClips(matching words: String, keeping: Bool = false) {
        clips.pickLabel = Paster.isAllowed ? "Paste" : "Copy"
        clips.show(ClipboardStore.shared.history.search(words), query: words, keeping: keeping)
        if !showsClips {
            showsClips = true
            showsGrid = false
            results.show([], announce: false)
        }
        layoutContent(listHeight: ClipboardView.height)
    }

    /// Something was copied, deleted or read back from disk.
    private func clipsChanged() {
        guard isVisible, showsClips else { return }
        showClips(matching: field.stringValue.trimmingCharacters(in: .whitespaces), keeping: true)
    }

    private func layoutContent(listHeight requested: CGFloat) {
        resultsHeight = requested
        let listHeight = waveform.isHidden ? requested : waveform.frame.height
        editor.isHidden = !showsEdit || !waveform.isHidden
        scroller.isHidden = showsEdit || showsGrid || showsClips || !waveform.isHidden
        clips.isHidden = showsEdit || !showsClips || !waveform.isHidden
        grid.isHidden = showsEdit || !showsGrid || !waveform.isHidden
        let hasList = listHeight > 0
        let height = Self.fieldHeight + listHeight + (hasList ? Self.footerHeight : 0)
        // The window is always as tall as the longest list, and only the
        // glass inside it changes size. Resizing the window itself costs
        // about 10 ms; moving a view costs almost nothing.
        let glassFrame = NSRect(x: Self.margin, y: Self.windowSize.height - Self.margin - height, width: Self.width, height: height)
        if glass.frame != glassFrame {
            glass.frame = glassFrame
            (panel.contentView as? ShadowView)?.shape = glassFrame
        }
        divider.frame = NSRect(x: 0, y: Self.fieldHeight - 1, width: Self.width, height: 1)
        divider.isHidden = !hasList
        // Always full height (the glass clips it), so its backing store is
        // made once instead of every time the row count changes.
        let fullHeight = ResultsView.height(for: Self.maxRows)
        let documentHeight = max(fullHeight, results.contentHeight)
        if scroller.frame.height != fullHeight {
            scroller.frame = NSRect(x: 0, y: Self.fieldHeight, width: Self.width, height: fullHeight)
        }
        if results.frame.height != documentHeight {
            results.frame = NSRect(x: 0, y: 0, width: Self.width, height: documentHeight)
        }
        if scroller.contentView.bounds.minY != 0 { results.scroll(.zero) }
        if grid.frame.height != EmojiGridView.height {
            grid.frame = NSRect(x: 0, y: Self.fieldHeight, width: Self.width, height: EmojiGridView.height)
        }
        if clips.frame.height != ClipboardView.height {
            clips.frame = NSRect(x: 0, y: Self.fieldHeight, width: Self.width, height: ClipboardView.height)
        }
        if showsEdit { editor.frame = NSRect(x: 0, y: Self.fieldHeight, width: Self.width, height: editor.height) }
        footer.frame = NSRect(x: 16, y: Self.fieldHeight + listHeight, width: Self.width - 38, height: Self.footerHeight - 6)
        footer.isHidden = !hasList || Self.footerHeight == 0
    }

    @objc func showActions() {
        guard isVisible, !voice.active else { return }
        let top = panel.convertToScreen(glass.frame)
        let origin = NSPoint(x: top.maxX - 13, y: top.maxY - Self.fieldHeight + 6)
        let menu: ActionList
        if showsGrid, !showsEdit, let selected = grid.selectedEmoji {
            menu = .emoji(selected, text: emoji.shown(selected), insert: { [weak self] in self?.insert(selected) },
                          versions: grid.versionsLabel, choose: { [weak self] in _ = self?.grid.showVersions() }, hide: hideNow)
        } else if showsEdit {
            menu = .edit(canReplace: editor.isReady, original: editor.showsOriginal,
                         replace: { [weak self] in self?.finishEdit(replacing: true) }, copy: { [weak self] in self?.finishEdit(replacing: false) },
                         toggle: { [weak self] in self?.editor.toggleOriginal() })
        } else if showsClips, let clip = clips.selectedClip {
            menu = .clip(clip, paste: { [weak self] in self?.paste(clip, plain: $0) },
                         preview: { [weak self] in self?.clips.togglePreview() }, hide: hideNow)
        } else if !showsGrid, !showsClips, let row = results.selectedRow {
            let query = field.stringValue
            movedSelection = true
            menu = .launcher(row, catalog: catalog, selection: selection?.text, hide: hideNow, pick: { [weak self] review in
                self?.activate(row, query: query, review: review)
            })
        } else {
            menu = .general(hide: hideNow)
        }
        ActionMenu.shared.show(menu, in: panel, anchor: origin)
    }

    // MARK: Picking

    private func activate(row index: Int, review: Bool = false) {
        guard !voice.active else { return }
        guard results.rows.indices.contains(index) else { return }
        activate(results.rows[index], query: field.stringValue, review: review)
    }

    private func activate(_ row: LauncherRow, query: String, review: Bool = false) {
        guard isVisible, !voice.active else { return }
        // Going on to Spotlight or the web still means Quickly had nothing for it.
        switch row.action {
        case .spotlight, .website: break
        default: missCandidate = nil
        }
        if mode == .launcher, !query.isEmpty {
            history.submit(query)
            if !historyLabel.isHidden { layoutQuery() }
        }
        switch row.action {
        case .website(let url):
            NSWorkspace.shared.open(url)
            Usage.record(.websiteOpened)
        case .event(let event):
            hideNow()
            event.open()
            return
        case .calendarAccess:
            hideNow()
            AgendaStore.shared.requestAccess { [weak self] in self?.open(typed: query) }
            return
        case .open(let item):
            catalog.open(item, query: query)
            if let snippet = SnippetStore.shared.snippet(for: item.id) {
                hideNow()
                paste(snippet)
                return
            }
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            // Copying an earlier answer again counts as a calculation too.
            Usage.record(.calculation)
            CalculationStore.shared.record(question: query, display: row.title, copyable: text)
        case .spotlight(let text):
            NSWorkspace.shared.showSearchResults(forQueryString: text)
            Usage.record(.spotlightSearch)
        case .compose(let request):
            hideNow()
            PanelEditor.show(request: request)
            return
        case .ask(let request):
            // Asking Claude for it isn't a miss: it's about to become a skill or an answer.
            missCandidate = nil
            Usage.record(.claudeAsked)
            ask(for: request)
            return
        case .build(let request):
            missCandidate = nil
            watch(SkillCenter.shared.build(request, selection: selection?.text))
            return
        case .skill(let id), .reviewChoice(let id):
            if let skill = SkillCenter.shared.skills.first(where: { $0.id == id }) {
                let selected = selection?.text
                hideNow()
                if case .reviewChoice = row.action {
                    ReviewWindowController.shared.show(skill: skill, selection: selected)
                } else if let arguments = row.arguments, !arguments.isEmpty {
                    SkillCenter.shared.launch(skill, arguments: arguments, review: review || NSEvent.modifierFlags.contains(.option), selection: selected)
                } else {
                    SkillCenter.shared.launch(skill, request: row.arguments == nil ? query : "", review: review || NSEvent.modifierFlags.contains(.option), selection: selected)
                }
                return
            }
        case .review(let id):
            hideNow()
            SkillCenter.shared.review(id)
            return
        case .cancelRun(let id):
            SkillCenter.shared.cancelRun(id)
        case .typeText(let text):
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            movedSelection = false
            update(query: text)
            return
        case .files(let text):
            let query = "/" + text
            field.stringValue = query
            field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
            movedSelection = false
            update(query: query)
            return
        case .mention(let id):
            guard let skill = SkillCenter.shared.skills.first(where: { $0.id == id }) else { return }
            let text = SkillMention.text(for: skill.manifest.title)
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            update(query: text)
            return
        case .mentionRun(let id, let rest, let needsReview):
            run(mentioned: id, with: rest, review: review || needsReview)
            return
        case .mentionChange(let id, let rest):
            guard let skill = SkillCenter.shared.skills.first(where: { $0.id == id }) else { return }
            watch(SkillCenter.shared.extend(skill, for: rest, selection: selection?.text))
            return
        case .run(let text):
            CommandCenter.shared.run(text)
            Usage.record(.terminalCommand)
        case .terminal(let text):
            hideNow()
            TerminalStore.shared.open(text)
            Usage.record(.terminalCommand)
            return
        case .stopCommand(let id):
            CommandCenter.shared.stop(id)
        case .file(let path):
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            Usage.record(.fileOpened)
        case .widget(let id):
            hideNow()
            SkillWidgets.shared.open(id, editing: review || NSEvent.modifierFlags.contains(.option))
            return
        case .connections(let request):
            (NSApp.delegate as? AppDelegate)?.showConnections(request)
            return
        case .theme(let description):
            onTheme?(description)
            return
        case .command(let command):
            hideNow()
            command.perform()
            return
        case .mac(let command):
            hideNow()
            MacControl.shared.perform(command)
            return
        case .activity(let id):
            hideNow()
            SkillsBrowserController.shared.showActivity(jobID: id)
            return
        case .watchBuild(let id):
            if let job = SkillCenter.shared.job(id) { watch(job) }
            return
        case .answer(let id, let text):
            SkillCenter.shared.answer(id, with: text)
            field.stringValue = ""
            prompt.isHidden = false
            showBuild()
            return
        case .health:
            hideNow()
            HealthWindowController.shared.show()
            return
        case .editText(let request):
            editedFrom = query
            edit(request)
            return
        case .window(let id):
            hideNow()
            if windows.show(id) {
                Usage.record(.windowSwitched)
            } else {
                ToastCenter.shared.show(Toast(symbol: "macwindow", title: "That window is gone", duration: 3))
            }
            return
        case .menu(let command):
            guard let app = menus.app else { return }
            hideNow()
            MenuReader.run(command, in: app) { outcome in
                switch outcome {
                case .ran: Usage.record(.menuCommand)
                case .gone, .disabled:
                    ToastCenter.shared.show(Toast(symbol: "filemenu.and.selection", title: "Couldn’t use “" + command.title.shortened(to: 40) + "”",
                                                  message: outcome == .disabled ? "It isn’t available right now." : "It’s no longer in the menus.", duration: 4))
                }
            }
            return
        case .clipboard:
            Usage.record(.clipboardOpened)
            show(.clipboard)
            return
        case .usage:
            hideNow()
            UsageWindowController.shared.show()
            return
        case .skills:
            hideNow()
            SkillsBrowserController.shared.show()
            return
        case .note:
            // Nothing to run yet. Keep the launcher open for the command.
            if isTerminal { return }
        }
        hide()
    }

    /// Works out what a request is, then acts on it: a saved skill's card, a
    /// choice between two, or a build in the background.
    private func ask(for request: String) {
        let center = SkillCenter.shared
        let selected = selection?.text
        let question = APIQuestion.wantsText(request)
        let matches = Connections.shared.matching(request)
        if question && !matches.isEmpty {
            hideNow()
            AnswerWindowController.shared.ask(request, using: matches)
            return
        }
        let hasConnectedSkill = center.skills.contains { $0.manifest.connected }
        guard !center.skills.isEmpty, !question || hasConnectedSkill else {
            if question && matches.isEmpty {
                hide()
                AnswerWindowController.shared.ask(request)
            } else {
                watch(center.build(request, selection: selected))
            }
            return
        }
        if !question, matches.isEmpty, center.startExactRequest(request) {
            hideNow()
            return
        }
        showNote("Looking for a skill…", staysFor: 30)
        Task {
            let routed = await center.route(request)
            // The panel may be closed, or showing something else, by now.
            let stillHere = panel.isVisible && field.stringValue.isEmpty
            if question {
                // The saved skill tells us which connection to query. A question
                // never opens its panel, runs a script or starts a new build.
                guard stillHere else { return }
                let ids: [String]
                switch routed {
                case .reuse(let id, _, _, _), .extend(let id): ids = [id]
                case .choose:
                    // Ambiguous account data needs a deliberate source choice.
                    (NSApp.delegate as? AppDelegate)?.showConnections(request)
                    return
                default: ids = []
                }
                let names = Set(center.skills.filter { ids.contains($0.id) }.flatMap { ($0.manifest.requests ?? []).map(\.connection) })
                let sources = Connections.shared.services.filter { names.contains($0.name) }
                hideNow()
                if !sources.isEmpty { AnswerWindowController.shared.ask(request, using: sources) }
                else if !names.isEmpty { (NSApp.delegate as? AppDelegate)?.showConnections(request) }
                else { AnswerWindowController.shared.ask(request) }
                return
            }
            switch routed {
            case .reuse(let id, let arguments, let missing, let confidence):
                guard let skill = center.skills.first(where: { $0.id == id }) else { break }
                if stillHere { hideNow() }
                // A trusted skill may run by itself, but only on a match that holds up twice.
                var runsByItself = false
                if center.isTrusted(skill), confidence >= 0.9, await center.isConfirmed(request, skillID: id, arguments: arguments) {
                    runsByItself = center.runIfTrusted(skill, arguments: arguments, confidence: confidence)
                }
                if !runsByItself {
                    ReviewWindowController.shared.show(skill: skill, arguments: arguments, missing: missing, selection: selected)
                }
            case .choose(let ids):
                let choices = ids.compactMap { id in center.skills.first { $0.id == id } }
                var rows = choices.map { LauncherRow(icon: .symbol("bolt.fill"), title: $0.manifest.title, detail: "Skill", action: .reviewChoice($0.id)) }
                rows.append(LauncherRow(icon: .symbol("sparkles"), title: "Build a new skill for this", action: .build(request)))
                if !stillHere { show(.launcher) }
                field.stringValue = ""
                prompt.isHidden = false
                setHome(false)
                results.show(rows)
                layoutContent(listHeight: ResultsView.height(for: rows.count))
            case .extend(let id):
                guard let skill = center.skills.first(where: { $0.id == id }) else { break }
                let job = center.extend(skill, for: request, selection: selected)
                if stillHere { watch(job) }
            case .build:
                let job = center.build(request, selection: selected)
                if stillHere { watch(job) }
            case .answer:
                if stillHere { hide() }
                AnswerWindowController.shared.ask(request)
            }
        }
    }

    /// Replaces the list with one line, and gets out of the way soon after.
    /// The panel is free at once: typing starts a new search.
    private func showNote(_ text: String, staysFor seconds: Double = 2.8) {
        field.stringValue = ""
        prompt.isHidden = false
        setHome(false)
        results.show([LauncherRow(icon: .symbol("sparkles"), title: text, action: .note)])
        layoutContent(listHeight: ResultsView.height(for: 1))
        noteGeneration += 1
        let generation = noteGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, noteGeneration == generation, field.stringValue.isEmpty, panel.isVisible,
                  results.rows.count == 1, case .note = results.rows[0].action else { return }
            hide()
        }
    }

    // MARK: Build mode

    /// Keeps the launcher on a build: what it's making, the newest steps,
    /// its question if it has one, and the review when it's ready. Escape
    /// hides the launcher and the build carries on, as before.
    private func watch(_ job: BuildJob) {
        watching = job.id
        noteGeneration += 1
        movedSelection = false
        field.stringValue = ""
        prompt.isHidden = false
        setHome(false)
        files.stop()
        showBuild()
    }

    /// For the debug commands: Ask Claude for `request`, or with nil go
    /// back to the newest build that's running or asking.
    func debugWatch(_ request: String?) {
        let center = SkillCenter.shared
        guard let job = request.map({ center.build($0) }) ?? center.jobs.first(where: { $0.active || $0.state == .asking || $0.state == .ready }) else { return }
        if !isVisible { show(.launcher) }
        watch(job)
    }

    /// For the debug commands: Return on the selected row.
    func debugPick() { activate(row: results.selection, review: false) }

    private func buildChanged() {
        guard watching != nil, isVisible, mode == .launcher else { return }
        showBuild(answer: field.stringValue.trimmingCharacters(in: .whitespaces))
    }

    /// Brings the launcher back to a build that's waiting on an answer.
    func answer(_ id: String) {
        guard let job = SkillCenter.shared.job(id), job.state == .asking else { return }
        show(.launcher)
        watch(job)
    }

    private func questionArrived(_ id: String) {
        guard let job = SkillCenter.shared.job(id), let question = job.question else { return }
        if watching == id, isVisible { return }
        let open = { [weak self] in self?.answer(id) ?? () }
        ToastCenter.shared.show(Toast(symbol: "questionmark.bubble.fill", title: "Claude has a question", message: question.text,
                                      duration: 20, onClick: open, action: .init(label: "Answer", handler: open)))
    }

    private func showBuild(answer typed: String = "") {
        guard let id = watching, let job = SkillCenter.shared.job(id) else {
            watching = nil
            watchedBuilding = nil
            return
        }
        let justFinished = job.state == .ready && watchedBuilding == id
        watchedBuilding = job.active ? id : nil
        showsGrid = false
        showsClips = false
        var rows: [LauncherRow] = []
        var selected = 0
        let name = job.title ?? job.sketch?.title ?? job.request.shortened(to: 52)
        // The field says what the launcher is busy with. Typing still starts a new search.
        prompt.text = QueryField.placeholder(job.state == .asking ? "Type your own answer" : job.request.shortened(to: 34))
        switch job.state {
        case .asking:
            rows.append(LauncherRow(icon: .symbol("questionmark.bubble"), title: job.question?.text ?? "Claude has a question",
                                    detail: name.shortened(to: 26), action: .note))
            selected = 1
            if !typed.isEmpty {
                rows.append(LauncherRow(icon: .symbol("arrow.turn.down.right"), title: typed, detail: "Send this answer", action: .answer(id, typed)))
            }
            for option in job.question?.options ?? [] {
                rows.append(LauncherRow(icon: .symbol("circle"), title: option, action: .answer(id, option)))
            }
            if rows.count == 1 {
                rows.append(LauncherRow(icon: .symbol("keyboard"), title: "Type your answer and press Return", action: .note))
            }
        case .ready:
            rows.append(LauncherRow(icon: .symbol("sparkles"), title: "Review: " + name, detail: "Ready", action: .review(id)))
            if let notes = job.report?.notes, !notes.isEmpty {
                rows.append(LauncherRow(icon: .symbol("text.bubble"), title: notes.firstLine, action: .review(id)))
            }
        case .failed, .cancelled, .discarded, .saved:
            rows.append(LauncherRow(icon: .symbol(job.state == .failed ? "exclamationmark.triangle" : "xmark.circle"),
                                    title: job.state == .failed ? "Couldn’t build this" : job.status, detail: "Details", action: .activity(id)))
            if let failure = job.failure, !failure.isEmpty {
                rows.append(LauncherRow(icon: .symbol("text.bubble"), title: failure.firstLine, action: .activity(id)))
            }
        case .queued, .building:
            rows.append(LauncherRow(icon: .symbol("waveform.path.ecg"), title: name, detail: job.status.shortened(to: 30), action: .activity(id)))
            if let sketch = job.sketch {
                rows.append(LauncherRow(icon: .symbol("square.dashed"), title: sketch.summary, detail: "Sketch", action: .activity(id)))
                rows.append(LauncherRow(icon: .symbol("slider.horizontal.3"), title: sketch.line, detail: "Sketch", action: .activity(id)))
            }
            // Newest first, without the step the top row already shows.
            let steps = (job.steps ?? []).reversed().filter { $0.text != job.status && $0.kind != .phase }
            for step in steps.prefix(Self.maxRows - rows.count - 1) {
                let symbol = step.kind == .message ? "text.bubble" : step.kind == .warning ? "hand.raised" : "terminal"
                rows.append(LauncherRow(icon: .symbol(symbol), title: step.text.firstLine,
                                        detail: step.time.formatted(date: .omitted, time: .standard), action: .activity(id)))
            }
            rows.append(LauncherRow(icon: .symbol("arrow.down.right.and.arrow.up.left"), title: "Esc keeps this building in the background", detail: "↩ opens Activity", action: .activity(id)))
        }
        if movedSelection, results.rows.count == rows.count { selected = results.selection }
        results.show(rows, selecting: min(selected, max(0, rows.count - 1)), announce: !job.active)
        layoutContent(listHeight: ResultsView.height(for: rows.count))
        if justFinished { results.playFinish(row: 0) }
    }

    // MARK: Emoji

    private func pickEmoji(at position: Int) {
        guard grid.items.indices.contains(position) else { return }
        insert(emoji.index.all[grid.items[position]])
    }

    /// A tone picked in the tray is remembered for that emoji. The person,
    /// woman or man picked comes up first next time, like any other pick.
    private func pickEmoji(_ version: EmojiGridView.Version) {
        let picked = emoji.index.all[version.index]
        if picked.hasTones { emoji.setTone(version.tone, for: picked) }
        insert(picked)
    }

    private func insert(_ picked: Emoji) {
        let text = emoji.shown(picked)
        let typed = field.stringValue.trimmingCharacters(in: .whitespaces)
        emoji.recordPick(picked, query: mode == .emoji ? typed : String(typed.dropFirst()))
        Usage.record(.emojiPicked, item: text)
        let place = grid.pickedFrame
        // Asked before the paste, which moves it along. The answer comes after the picker is gone.
        if Paster.isAllowed, let app = TextSelection.source {
            let picked = CACurrentMediaTime()
            InsertionPoint.find(in: app) { caret in
                guard let caret, CACurrentMediaTime() - picked < EmojiLift.patience else { return }
                EmojiLift.fly(text, from: place, to: caret)
            }
        }
        hideNow()
        if !Paster.paste(text) {
            ToastCenter.shared.show(Toast(title: "Copied \(text)", message: "Press ⌘V to paste it.", duration: 3))
            Paster.askOnce()
        }
    }

    /// Puts a snippet's text into the app in front, or on the clipboard when Quickly isn't allowed to paste.
    func paste(_ snippet: Snippet) {
        let text = snippet.filled(clipboard: NSPasteboard.general.string(forType: .string))
        if !Paster.paste(text) {
            ToastCenter.shared.show(Toast(symbol: "text.quote", title: "Copied “\(snippet.name)”", message: "Press ⌘V to paste it.", duration: 3))
            Paster.askOnce()
        }
    }

    // MARK: Menus

    private func row(for command: MenuCommand) -> LauncherRow {
        LauncherRow(icon: menus.app?.bundleURL.map { .file($0.path) } ?? .symbol("filemenu.and.selection"),
                    title: command.title.shortened(to: 60), detail: command.detail, action: .menu(command))
    }

    /// ">" looks only in the menus of the app in front.
    private func menuRows(_ text: String) -> [LauncherRow] {
        func note(_ title: String) -> [LauncherRow] { [LauncherRow(icon: .symbol("filemenu.and.selection"), title: title, action: .note)] }
        guard Paster.isAllowed else {
            return [LauncherRow(icon: .symbol("filemenu.and.selection"), title: "Allow Accessibility to search menus", detail: "Health Check", action: .health)]
        }
        usesMenus = true
        menus.prepare()
        guard let name = menus.app?.localizedName else { return note("Open Quickly over another app to search its menus") }
        let found = text.isEmpty ? Array(menus.commands.prefix(Self.maxRows)) : MenuCommand.search(text, in: menus.commands, limit: Self.maxRows)
        if !found.isEmpty { return found.map(row(for:)) }
        return note(menus.isDone ? "Nothing in " + name + "’s menus matches" : "Reading " + name + "’s menus…")
    }

    /// More of the menus are in. The selection stays where it is, so a menu
    /// command never slides under a Return that was meant for something else.
    private func menusArrived() {
        guard isVisible, usesMenus, !showsEdit, !voice.active, mode == .launcher, watching == nil else { return }
        keptSelection = results.selectedRow
        update(query: field.stringValue)
        keptSelection = nil
    }

    // MARK: Calculations

    /// "calc history" lists the answers copied lately. Words after it narrow the list, and Return copies one again.
    private func calculationRows(_ text: String) -> [LauncherRow] {
        let store = CalculationStore.shared
        func note(_ title: String) -> [LauncherRow] { [LauncherRow(icon: .symbol("clock.arrow.circlepath"), title: title, action: .note)] }
        guard LauncherHistory.shared.enabled else { return note("Launcher history is off in Settings") }
        let found = store.history.search(text, limit: Self.maxRows)
        if found.isEmpty { return note(store.history.entries.isEmpty ? "Answers you copy will show up here" : "No calculation matches") }
        return found.map { entry in
            // "2+2 = 4" already says what was asked. "€17.03" doesn't.
            let title = entry.display.contains("=") ? entry.display : entry.question + " = " + entry.display
            return LauncherRow(icon: .symbol("equal.circle"), title: title.shortened(to: 70),
                               detail: entry.date.formatted(.relative(presentation: .named)), action: .copy(entry.copyable))
        }
    }

    // MARK: Windows

    /// "windows" lists every app's open windows. Words after it narrow the list.
    private func windowRows(_ text: String) -> [LauncherRow] {
        func note(_ title: String) -> [LauncherRow] { [LauncherRow(icon: .symbol("macwindow.on.rectangle"), title: title, action: .note)] }
        guard Paster.isAllowed else {
            return [LauncherRow(icon: .symbol("macwindow.on.rectangle"), title: "Allow Accessibility to list windows", detail: "Health Check", action: .health)]
        }
        usesWindows = true
        windows.prepare()
        let found = OpenWindow.search(text, in: windows.windows, limit: Self.maxRows)
        if found.isEmpty {
            return note(!windows.isDone ? "Looking for windows…" : text.isEmpty ? "No windows are open" : "No window matches")
        }
        return found.map { window in
            LauncherRow(icon: windows.iconPath(for: window.id).map { .file($0) } ?? .symbol("macwindow"),
                        title: window.title.shortened(to: 70),
                        detail: window.isMinimized ? window.app + ", minimized" : window.title == window.app ? "Window" : window.app,
                        action: .window(window.id))
        }
    }

    /// More apps have answered. The selection stays on the row it was on.
    private func windowsArrived() {
        guard isVisible, usesWindows, !showsEdit, !voice.active, mode == .launcher, watching == nil,
              OpenWindow.query(field.stringValue.trimmingCharacters(in: .whitespaces)) != nil else { return }
        keptSelection = results.selectedRow
        update(query: field.stringValue)
        keptSelection = nil
    }

    // MARK: Selected text

    private func words(in text: String) -> Int { text.split(separator: " ").count }

    /// Asked for as the launcher opens, and answered in the background a few
    /// milliseconds later. An app that's slow to answer never holds this up.
    private func readSelection() {
        guard TextSelection.isEnabled, let app = TextSelection.source else { return }
        let generation = hideGeneration
        TextSelection.read(from: app) { [weak self] found in
            guard let self, let found, isVisible, mode == .launcher, hideGeneration == generation, watching == nil, !showsEdit else { return }
            selection = found
            if DebugCommands.isInstalled {
                DebugCommands.log(String(format: "selection: %d characters, editable %@, %.1f ms after opening", found.text.count,
                                         String(found.isEditable), (CACurrentMediaTime() - showStarted) * 1000))
            }
            prompt.text = QueryField.placeholder(emptyLabel)
            if !field.stringValue.isEmpty, !voice.active {
                keptSelection = movedSelection ? results.selectedRow : nil
                update(query: field.stringValue)
                keptSelection = nil
            }
            if CACurrentMediaTime() - lastEditorWarm > 60 {
                lastEditorWarm = CACurrentMediaTime()
                DispatchQueue.global(qos: .utility).async { AppleTextEditor.prewarm() }
            }
        }
    }

    private func edit(_ request: String) {
        guard let selection, !showsEdit || editor.isReady else { return }
        if !showsEdit {
            showsEdit = true
            editor.begin(with: selection)
        }
        field.stringValue = ""
        prompt.isHidden = false
        prompt.text = QueryField.placeholder(emptyLabel)
        setHome(false)
        setFieldLabel("Ask for another change")
        ghost.clear()
        layoutContent(listHeight: editor.height)
        editor.edit(request)
    }

    private func endEdit() {
        guard showsEdit else { return }
        showsEdit = false
        editor.cancel()
        prompt.text = QueryField.placeholder(emptyLabel)
        setFieldLabel(mode.label)
    }

    private func finishEdit(replacing: Bool) {
        guard editor.isReady, let selection else { return }
        let text = editor.result
        Usage.record(.textEdited)
        hideNow()
        func copy(_ title: String, _ message: String) {
            ActionList.copy(text)
            ToastCenter.shared.show(Toast(symbol: "doc.on.doc", title: title, message: message, duration: 4))
        }
        guard replacing else { return copy("Copied", "Press ⌘V to paste it.") }
        // The wrong place is worse than no place: only paste over the text this came from.
        selection.check { stillThere in
            if !stillThere { copy("Copied instead", "The selected text changed, so Quickly left it alone.") }
            else if !Paster.paste(text) { copy("Copied", "Press ⌘V to paste it.") }
        }
    }

    /// For the debug commands: what the edit is showing.
    var editState: String {
        "editing=\(showsEdit) ready=\(editor.isReady) selection=\(selection?.text.count ?? -1) result=\(editor.result)"
    }

    // MARK: Clipboard

    private func paste(_ clip: Clip, plain: Bool) {
        guard ClipboardStore.shared.write(clip, plain: plain) else {
            ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle", title: "Couldn’t paste that", message: "Its file is gone.", duration: 3))
            return
        }
        Usage.record(.clipPasted)
        hideNow()
        if !Paster.pasteClipboard() {
            ToastCenter.shared.show(Toast(title: "Copied", message: "Press ⌘V to paste it.", duration: 3))
            if !ClipboardStore.shared.isTesting { Paster.askOnce() }
        }
    }

    // MARK: Development

    /// For the debug commands: what the clipboard history is showing.
    var clipState: String {
        "visible=\(isVisible) typed=\(field.stringValue) clips=\(clips.clips.count) selected=\(clips.selectedClip?.title ?? "-") previewing=\(clips.isPreviewing)"
    }

    /// Opens with an example typed and nothing run, or in another mode when
    /// there's no text. For the What It Does page in Settings.
    func showExample(_ text: String?, mode: Mode = .emoji) {
        Usage.record(.exampleTried)
        guard let text else { return show(mode) }
        open(typed: text)
    }

    /// Opens with this in the field, as if it had just been typed.
    func open(typed text: String) {
        show()
        endRecall()
        field.stringValue = text
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        update(query: text)
    }

    /// Types into the field as if from the keyboard. Used by the benchmark.
    func simulateTyping(_ text: String) {
        endRecall()
        field.stringValue = text
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        let start = CACurrentMediaTime()
        update(query: text)
        let updated = CACurrentMediaTime()
        list.displayIfNeeded()
        let drawn = CACurrentMediaTime()
        // Sending the frame to the window server is part of the cost too.
        CATransaction.flush()
        let sent = CACurrentMediaTime()
        if showsGrid { Perf.shared.recordEmoji((sent - start) * 1000) } else { Perf.shared.recordSearch((sent - start) * 1000) }
        guard DebugCommands.isInstalled else { return }
        DebugCommands.log(String(format: "%@: update %.2f ms, draw %.2f ms, commit %.2f ms", text, (updated - start) * 1000,
                                 (drawn - updated) * 1000, (sent - drawn) * 1000))
    }

    /// A text field's cell is what assistive apps ask, so the name goes on both.
    private func setFieldLabel(_ label: String) {
        field.setAccessibilityLabel(label)
        field.cell?.setAccessibilityLabel(label)
    }

    func pickSelection() {
        if showsClips { clips.activate(plain: false) } else if showsGrid { grid.activate(choosingVersion: false) } else { activate(row: results.selection) }
    }

    func chooseTone() { grid.activate(choosingVersion: true) }
    func moveInGrid(dx: Int, dy: Int) {
        if showsClips { clips.move(by: dy) }
        else if showsGrid { grid.move(dx: dx, dy: dy) }
        else if dy != 0 { results.moveVertical(by: dy) }
        else if results.isHome { results.moveSelection(by: dx) }
    }

    var rowTitles: [String] { results.rows.map(\.title) }
    var selectedTitle: String { results.selectedRow?.title ?? "" }
    var windowNumber: Int { panel.windowNumber }
}

/// A plain view with its origin at the top left.
final class FlippedView: NSView {
    let rim = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        rim.opacity = 0
        rim.startPoint = CGPoint(x: 0, y: 0.5)
        rim.endPoint = CGPoint(x: 1, y: 0.5)
        rim.colors = [NSColor.clear.cgColor, NSColor.white.withAlphaComponent(0.85).cgColor, NSColor.clear.cgColor]
        rim.frame = NSRect(x: (LauncherController.width - 210) / 2, y: 0, width: 210, height: 2)
        layer?.addSublayer(rim)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // The expanding surface supplies its own background and outer rim.
    // Draw only the controls into the departing layer, without a nested shell.
    private var capturingForeground = false
    func foregroundSnapshot() -> CGImage? {
        capturingForeground = true
        defer { capturingForeground = false }
        return SettingsTransition.snapshot(self)
    }

    private static let falloff = NSGradient(starting: .clear, ending: NSColor.black.withAlphaComponent(0.34))!

    override func draw(_ dirtyRect: NSRect) {
        guard !capturingForeground else { return }
        let radius = QuicklyStyle.launcherRadius - 0.5
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        // Opaque paper under the highlights keeps wallpaper and windows
        // out of the contrast calculation, even with Reduce Transparency off.
        QuicklyStyle.surface.setFill()
        path.fill()
        // Like Dict's panel: the dark surface falls away toward its bottom edge.
        if effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            Self.falloff.draw(in: path, angle: 90)
        }
        if let finish = ThemeStore.shared.style.finish(for: effectiveAppearance) {
            finish.drawSurface(path)
            return
        }
        let ink = QuicklyStyle.text
        NSGradient(colors: [ink.withAlphaComponent(0.062), ink.withAlphaComponent(0.008),
                            ink.withAlphaComponent(0.032)])?.draw(in: path, angle: 32)
        ink.withAlphaComponent(0.20).setStroke()
        path.stroke()
        path.addClip()
        NSGradient(starting: NSColor.white.withAlphaComponent(0.28), ending: .clear)?
            .draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: 1.5), angle: 90)
    }

    override var isFlipped: Bool { true }
}

/// The window's root view. It draws the soft shadow around the glass (the
/// system's window shadow would be a square around a rounded panel) and
/// treats a click in the clear margin as a click outside.
final class ShadowView: NSView {
    private let shadowLayer = CALayer()
    private let cutout = CAShapeLayer()
    var onClickOutside: (() -> Void)?
    var cornerRadius: CGFloat = 22 { didSet { updateShadow() } }
    var shadowOpacity: Float = 0.30 {
        didSet { shadowLayer.shadowOpacity = shadowOpacity }
    }
    var shadowRadius: CGFloat = 26 {
        didSet { shadowLayer.shadowRadius = shadowRadius }
    }
    var shadowOffset = CGSize(width: 0, height: -12) {
        didSet { shadowLayer.shadowOffset = shadowOffset }
    }

    /// The rounded rectangle casting the shadow, in this view's coordinates.
    var shape: NSRect = .zero {
        didSet { updateShadow() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = shadowOpacity
        shadowLayer.shadowRadius = shadowRadius
        shadowLayer.shadowOffset = shadowOffset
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
        let rounded = CGPath(roundedRect: shape, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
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

extension String {
    /// "~/Apps/Project/…/Sources/Models": the start and the end of a long path.
    func shortenedInTheMiddle(to limit: Int) -> String {
        guard count > limit else { return self }
        let keep = (limit - 1) / 2
        return prefix(keep) + "…" + suffix(limit - 1 - keep)
    }
}

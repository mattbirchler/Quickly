import AppKit
import QuicklyKit

extension ActionList {
    static func general(hide: @escaping () -> Void = {}) -> Self {
        var menu = Self(title: "Quickly")
        menu.add("Settings", "gearshape") { (NSApp.delegate as? AppDelegate)?.showPreferences(home: false) }
        menu.home()
        menu.add("API Connections", "link") { (NSApp.delegate as? AppDelegate)?.showConnections("") }
        menu.add("New Skill…", "plus") { hide(); PanelEditor.show() }
        menu.add("Open Skills", "bolt") { hide(); SkillsBrowserController.shared.show() }
        menu.add("Show Activity", "clock") { hide(); SkillsBrowserController.shared.showActivity() }
        menu.add("Show Usage", "chart.bar") { hide(); UsageWindowController.shared.show() }
        for command in [LauncherCommand.restart, .quit] {
            menu.add(command.rawValue, command.symbol) { hide(); command.perform() }
        }
        return menu
    }

    private mutating func home() {
        add("Customize Home", "slider.horizontal.3") { (NSApp.delegate as? AppDelegate)?.showPreferences(home: true) }
    }

    static func launcher(_ row: LauncherRow, catalog: AppCatalog, selection: String?, hide: @escaping () -> Void,
                         pick: @escaping (Bool) -> Void) -> Self {
        var menu = Self(title: row.title)
        switch row.action {
        case .open(let app):
            if app.bundleID == Bundle.main.bundleIdentifier { return .general(hide: hide) }
            menu.add(app.kind == .shortcut ? "Run Shortcut" : app.kind == .snippet ? (Paster.isAllowed ? "Paste" : "Copy") : "Open",
                     app.kind == .shortcut ? "play" : app.kind == .snippet ? "text.quote" : "arrow.up.right.square") { pick(false) }
            if app.kind == .app {
                if let process = catalog.runningApp(app) {
                    menu.add("Quit " + app.title, "power") {
                        hide()
                        if !process.isTerminated && !process.terminate() { notify("Couldn’t quit " + app.title) }
                    }
                    if !process.isHidden {
                        menu.add("Hide " + app.title, "eye.slash") {
                            hide()
                            // The same count as "hide others": one more Mac command.
                            if process.hide() { Usage.record(.macCommand, item: "Hide an App") } else { notify("Couldn’t hide " + app.title) }
                        }
                    }
                    menu.add("Force Quit " + app.title, "xmark.octagon") {
                        hide()
                        MacControl.shared.perform(.forceQuitApp(process.localizedName ?? app.title))
                    }
                }
                menu.pin(app.id, active: true)
                menu.shortcut(app.id)
                menu.alias(app.id)
                menu.fileTools(app.url.path, hide: hide)
            } else if app.kind == .snippet {
                menu.alias(app.id)
                if let snippet = SnippetStore.shared.snippet(for: app.id) {
                    menu.add("Copy Text", "doc.on.doc") { copy(snippet.filled(clipboard: NSPasteboard.general.string(forType: .string))); hide() }
                }
                menu.add("Edit Snippets", "slider.horizontal.3") { hide(); (NSApp.delegate as? AppDelegate)?.showPreferences(home: false) }
            } else if app.kind == .shortcut {
                menu.alias(app.id)
                menu.add("Edit in Shortcuts", "square.and.pencil") { hide(); NSWorkspace.shared.open(app.url) }
                menu.add("Copy Name", "doc.on.doc") { copy(app.title); hide() }
            } else if app.kind == .link {
                menu.alias(app.id)
                if app.url.isFileURL { menu.fileTools(app.url.path, hide: hide) } else { menu.add("Copy Link", "link") { copy(app.url.absoluteString); hide() } }
                menu.add("Edit Quicklinks", "slider.horizontal.3") { hide(); (NSApp.delegate as? AppDelegate)?.showPreferences(home: false) }
            } else if app.kind == .folder {
                menu.alias(app.id)
                menu.fileTools(app.url.path, hide: hide)
            }
        case .skill(let id), .reviewChoice(let id):
            guard let skill = SkillCenter.shared.skills.first(where: { $0.id == id }) else { return .general(hide: hide) }
            if case .skill = row.action { menu.add("Run Skill", "play") { pick(false) } }
            menu.add("Review Inputs", "list.bullet.rectangle") { pick(true) }
            if let selection, skill.manifest.selectionField == nil, let field = skill.manifest.textField {
                menu.add("Use Selected Text", "character.cursor.ibeam") {
                    hide()
                    ReviewWindowController.shared.show(skill: skill, arguments: row.arguments ?? [:], selection: selection, into: field)
                }
            }
            menu.skillTools(skill, active: true, hide: hide)
        case .file(let path):
            menu.add("Open File", "doc") { pick(false) }
            menu.fileTools(path, hide: hide)
        case .website(let url):
            menu.add("Open Website", "globe") { pick(false) }
            menu.add("Copy URL", "link") { copy(url.absoluteString); hide() }
        case .event(let event):
            if event.meeting != nil { menu.add("Join Meeting", "video") { hide(); event.join() } }
            menu.add("Show Details", "calendar") { hide(); event.show(); Usage.record(.eventOpened) }
            if let link = event.meeting { menu.add("Copy Meeting Link", "link") { copy(link.absoluteString); hide() } }
            menu.add("Copy Event Title", "doc.on.doc") { copy(row.title); hide() }
        case .copy:
            menu.add("Copy Result", "equal.circle") { pick(false) }
        case .activity(let id):
            menu.add("Show Activity", "waveform.path.ecg") { pick(false) }
            if let id, SkillCenter.shared.job(id)?.active == true {
                menu.add("Cancel Build", "stop.circle") { SkillCenter.shared.cancelBuild(id); hide() }
            }
            return menu
        case .review(let id):
            menu.add("Review", "doc") { pick(false) }
            menu.add("Show Build Activity", "waveform.path.ecg") { hide(); SkillsBrowserController.shared.showActivity(jobID: id) }
        case .ask(let text):
            menu.add(row.title, "arrow.turn.down.left") { pick(false) }
            menu.add("Create a Panel…", "rectangle.badge.plus") { hide(); PanelEditor.show(request: text) }
        case .compose, .files, .mention, .mentionRun, .mentionChange, .spotlight, .build, .theme, .skills, .health, .editText, .menu, .window, .typeText, .clipboard, .usage, .watchBuild, .answer, .calendarAccess:
            menu.add(row.title, "arrow.turn.down.left") { pick(false) }
        case .run(let text):
            menu.add("Run Command", "play") { pick(false) }
            menu.add("Open in " + TerminalStore.shared.current.name, "terminal") { hide(); TerminalStore.shared.open(text) }
            menu.add("Copy Command", "doc.on.doc") { copy(text); hide() }
        case .terminal(let text):
            menu.add(row.title, "terminal") { pick(false) }
            menu.add("Run Command", "play") { hide(); CommandCenter.shared.run(text) }
            menu.add("Copy Command", "doc.on.doc") { copy(text); hide() }
        case .stopCommand:
            menu.add("Stop Command", "stop.circle") { pick(false) }
        case .cancelRun:
            menu.add("Cancel Run", "stop.circle") { pick(false) }
            menu.add("Show Activity", "clock") { hide(); SkillsBrowserController.shared.showActivity() }
        case .connections:
            menu.add(row.title, "link") { pick(false) }
        case .widget(let id):
            menu.add("Edit Widget…", "slider.horizontal.3") { hide(); SkillWidgets.shared.open(id, editing: true) }
            menu.add("Open Skill", "arrow.up.right.square") { pick(false) }
            menu.add("Refresh Widget", "arrow.clockwise") { SkillWidgets.shared.refresh(id, force: true) }
            if let value = row.snapshot?.value { menu.add("Copy Value", "doc.on.doc") { copy(value); hide() } }
            menu.add("Unpin Widget", "pin.slash") { SkillWidgets.shared.unpin(id) }
            menu.home()
            return menu
        case .command(let command):
            menu.add(command.rawValue, command.symbol) { pick(false) }
            menu.add("Settings", "gearshape") { (NSApp.delegate as? AppDelegate)?.showPreferences(home: false) }
        case .mac(let command):
            menu.add(command.title, command.symbol) { pick(false) }
            if let id = command.id { menu.shortcut(id) }
        case .note:
            return .general(hide: hide)
        }
        if let key = row.homeKey, !key.hasPrefix("event:"), !key.hasPrefix("site:") {
            menu.add(HomeStore.shared.hidden.contains(key) ? "Allow on Home" : "Hide from Home", "eye.slash") {
                HomeStore.shared.toggleHidden(key)
            }
        }
        menu.home()
        return menu
    }

    private mutating func fileTools(_ path: String, hide: @escaping () -> Void) {
        add("Show in Finder", "folder") {
            hide()
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        add("Copy Path", "doc.on.doc") { Self.copy(path); hide() }
    }

    private mutating func skillTools(_ skill: Skill, active: Bool = false, hide: @escaping () -> Void = {}) {
        pin("skill:" + skill.id, active: active)
        shortcut(skill.id)
        alias("skill:" + skill.id)
        if PanelDraft.read(skill) != nil {
            add("Edit Panel", "rectangle.and.pencil.and.ellipsis") { hide(); PanelEditor.show(original: skill) }
        }
        add("Customize Skill", "slider.horizontal.3") { hide(); ReviewWindowController.shared.show(skill: skill, customize: true) }
        if active {
            add("Open in Skills", "bolt") { hide(); SkillsBrowserController.shared.show(selecting: skill.id) }
        }
        add("Open in Editor", "square.and.pencil") { hide(); SkillsBrowserController.shared.openInEditor(skill) }
        add("Show in Finder", "folder") { hide(); SkillsBrowserController.shared.reveal(skill) }
    }

    static func library(_ skill: Skill) -> Self {
        var menu = Self(title: skill.manifest.title)
        menu.add("Run Skill", "play") { SkillCenter.shared.launch(skill) }
        menu.add("Review Inputs", "list.bullet.rectangle") { ReviewWindowController.shared.show(skill: skill) }
        menu.skillTools(skill)
        menu.add("Duplicate Skill", "plus.square.on.square") { SkillsBrowserController.shared.duplicate(skill) }
        menu.add("Export Skill…", "square.and.arrow.up") { SkillsBrowserController.shared.export(skill) }
        return menu
    }

    static func review(_ model: ReviewModel) -> Self {
        let card = ReviewWindowController.shared
        var menu = Self(title: model.skill.manifest.title)
        if !model.isImport && !model.customizing && !model.customizationDraft && !model.dictating, case .success = model.checked {
            menu.add(model.widgetReview?.action ?? "Run Skill", "play", "⌘↩") { card.run() }
        }
        menu.add(model.showsScript ? "Hide Script" : "Show Script", "terminal", "⌘D") { model.showsScript.toggle() }
        if model.widgetReview == nil && !model.isDraft && !model.isImport {
            menu.pin("skill:" + model.skill.id, active: false)
            menu.shortcut(model.skill.id)
            menu.add("Customize Skill", "slider.horizontal.3", "⌘L") { model.customizing = true; model.feedbackFocusTick += 1 }
            menu.add("Show in Finder", "folder") { SkillsBrowserController.shared.reveal(model.skill) }
        }
        menu.add("Close", "xmark") { card.cancel() }
        return menu
    }

    static func panel(_ session: PanelSession) -> Self {
        var menu = Self(title: session.skill.manifest.title)
        if session.mode == .temporary {
            menu.add("Save as Skill…", "plus") { PanelEditor.show(temporary: session.skill) }
            menu.add("Close Panel", "xmark") { PanelHost.shared.close(session.id) }
            return menu
        }
        menu.add("Open in Skills", "bolt") { SkillsBrowserController.shared.show(selecting: session.skill.id) }
        if session.snapshot != nil {
            menu.add(session.widgetReview?.original == nil ? "Pin Widget to Home" : "Update Widget…", "chart.xyaxis.line") { SkillWidgets.shared.confirmPin(session) }
        }
        menu.pin("skill:" + session.skill.id, active: false)
        menu.shortcut(session.skill.id)
        menu.add("Close Panel", "xmark") { PanelHost.shared.close(session.id) }
        return menu
    }

    static func activity(_ item: SkillsBrowserModel.Activity) -> Self {
        var menu = Self(title: item.title)
        let center = SkillCenter.shared
        switch item.kind {
        case .job(let job):
            if job.state == .ready { menu.add("Review", "doc") { center.review(job.id) } }
            if job.state == .building || job.state == .queued { menu.add("Cancel Build", "stop.circle") { center.cancelBuild(job.id) } }
            menu.add("Show Transcript", "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([center.folder(for: job).appendingPathComponent("transcript.jsonl")])
            }
        case .run(let run):
            if let skill = center.skills.first(where: { $0.id == run.skillID }) {
                menu.add("Run Again…", "arrow.clockwise") { ReviewWindowController.shared.show(skill: skill, arguments: run.arguments) }
                menu.add("Open in Skills", "bolt") { SkillsBrowserController.shared.show(selecting: skill.id) }
            }
            if !run.message.isEmpty { menu.add("Copy Result", "doc.on.doc") { copy(run.message) } }
        }
        return menu
    }

    static func edit(canReplace: Bool, original: Bool, replace: @escaping () -> Void, copy: @escaping () -> Void, toggle: @escaping () -> Void) -> Self {
        var menu = Self(title: "Edited Text")
        guard canReplace else { return menu }
        menu.add("Replace Selected Text", "character.cursor.ibeam", perform: replace)
        menu.add("Copy", "doc.on.doc", perform: copy)
        menu.add(original ? "Show Edited" : "Show Original", "arrow.left.arrow.right", "⌘Y", perform: toggle)
        return menu
    }

    static func clip(_ clip: Clip, paste: @escaping (_ plain: Bool) -> Void, preview: @escaping () -> Void,
                     hide: @escaping () -> Void) -> Self {
        let store = ClipboardStore.shared
        let verb = Paster.isAllowed ? "Paste" : "Copy"
        var menu = Self(title: clip.title.shortened(to: 40))
        menu.add(verb, "doc.on.clipboard", "↩") { paste(false) }
        if clip.rich != nil { menu.add(verb + " as Plain Text", "textformat", "⌥↩") { paste(true) } }
        if clip.kind == .file { menu.add(verb + " Path", "textformat", "⌥↩") { paste(true) } }
        if Paster.isAllowed {
            menu.add("Copy", "doc.on.doc") {
                hide()
                if !store.write(clip) { notify("Couldn’t copy that") }
            }
        }
        if clip.kind == .link, let url = URL(string: clip.text) {
            menu.add("Open Link", "globe") { hide(); NSWorkspace.shared.open(url); Usage.record(.websiteOpened) }
        }
        if clip.kind == .file {
            menu.add("Show in Finder", "folder") {
                hide()
                NSWorkspace.shared.activateFileViewerSelecting(clip.paths.map { URL(fileURLWithPath: $0) })
            }
        }
        menu.add("Preview", "eye", "⌘Y", perform: preview)
        if clip.kind == .text || clip.kind == .link, !clip.text.isEmpty {
            menu.add("Save as Snippet", "text.quote") {
                let words = clip.text.split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: " ")
                SnippetStore.shared.add(name: String(words.prefix(40)), text: clip.text)
                notify("Saved as a snippet. Name it in Settings, under Search.")
            }
        }
        menu.add("Delete", "trash", "⌘⌫") { store.remove(clip.id) }
        if let app = clip.source, app.id != nil {
            menu.add("Don’t Save Copies from \(app.name)", "nosign") {
                store.exclude(app)
                notify("Copies from \(app.name) won’t be saved")
            }
        }
        return menu
    }

    static func emoji(_ emoji: Emoji, text: String, insert: @escaping () -> Void, versions: String?, choose: @escaping () -> Void,
                      hide: @escaping () -> Void) -> Self {
        var menu = Self(title: text + "  " + emoji.name)
        menu.add(Paster.isAllowed ? "Paste Emoji" : "Copy Emoji", "face.smiling", perform: insert)
        if Paster.isAllowed { menu.add("Copy Emoji", "doc.on.doc") { copy(text); hide() } }
        if let versions { menu.add(versions == "Versions" ? "Choose Version" : "Choose Skin Tone", "hand.raised", perform: choose) }
        menu.add("Copy Name", "textformat") { copy(emoji.name); hide() }
        return menu
    }
}

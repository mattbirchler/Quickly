import AppKit
import QuicklyKit
import QuartzCore
import notify

/// Lets a script drive a development build:
///
///     open Quickly.app --args --debug-commands
///     notifyutil -p me.birchtree.Quickly.debug.toggle
///
/// Text for `type` is read from a file, since these notifications carry
/// no payload.
enum DebugCommands {
    private static var tokens: [Int32] = []
    static let folder = AppDelegate.supportFolder.appendingPathComponent("debug", isDirectory: true)

    private(set) static var isInstalled = false

    /// For screenshots to share: Home's Upcoming events shows made-up ones
    /// and the timing line stays empty. Only a development build started
    /// with both arguments does this.
    nonisolated static let forScreenshots = CommandLine.arguments.contains("--debug-commands")
        && CommandLine.arguments.contains("--screenshots")

    static func install(launcher: LauncherController) {
        isInstalled = true
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if DEBUG
        // Preview a saved skill by ID without asking Claude or running it.
        listen("reviewskill") {
            let id = (try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? ""
            if let skill = SkillCenter.shared.skills.first(where: { $0.id == id.trimmingCharacters(in: .newlines) }) {
                ReviewWindowController.shared.show(skill: skill)
            }
        }
        if CommandLine.arguments.contains("--speech-fixture") {
            Dictation.testAudio = folder.appendingPathComponent("speech.wav")
            listen("holddown") { launcher.shortcutPressed(at: CACurrentMediaTime()) }
            listen("holdup") { launcher.shortcutReleased() }
            listen("speechtest") {
                if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                              timestamp: CACurrentMediaTime(), windowNumber: launcher.windowNumber,
                                              context: nil, characters: "d", charactersIgnoringModifiers: "d",
                                              isARepeat: false, keyCode: 2) {
                    NSApp.sendEvent(key)
                }
            }
        }
        #endif
        listen("health") { HealthWindowController.shared.show() }
        listen("usage") {
            UsageWindowController.shared.show()
            try? String(UsageWindowController.shared.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        #if DEBUG
        // Fills the development build's own counts with two made-up years.
        listen("usagesample") { UsageStore.shared.fillWithSample() }
        // Before the window has been opened: start it on the year.
        listen("usageyear") { UsageView.startsOnYear = true }
        #endif
        // Ask Claude for the request in type.txt and follow the build in the launcher.
        listen("askwatch") {
            let text = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            launcher.debugWatch(text.isEmpty ? nil : text)
        }
        listen("rewatch") { launcher.debugWatch(nil) }
        // "pick" is registered once, further down. Two would press Return twice.
        // Opens the Skills window on the skill whose id is in type.txt.
        listen("browserskill") {
            let id = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            SkillsBrowserController.shared.show(selecting: id)
            try? String(SkillsBrowserController.shared.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        // Discards the drafts whose job ids are in type.txt, one per line.
        listen("discard") {
            let text = (try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? ""
            for id in text.split(whereSeparator: \.isNewline) where SkillCenter.shared.job(String(id))?.state == .ready { SkillCenter.shared.discard(String(id)) }
        }
        // Records the command in type.txt as a refused Bash call on the newest draft.
        listen("fakedenial") {
            let text = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let job = SkillCenter.shared.jobs.first(where: { $0.state == .ready }) { SkillCenter.shared.debugRefuse(job.id, BuildDenial(tool: "Bash", what: text)) }
        }
        // Allows the first read-only refusal on the newest draft, as the card's Allow Once button does.
        listen("allowfirst") {
            guard let job = SkillCenter.shared.jobs.first(where: { $0.state == .ready }),
                  let denial = job.denials.first(where: { $0.allowOnceRule != nil }) else { return log("allowfirst: nothing to allow") }
            log("allowfirst: \(denial.allowOnceRule ?? "")")
            SkillCenter.shared.allowOnce(job.id, denial)
        }
        // Sends the text in type.txt as a change request for the newest draft.
        listen("askchange") {
            let text = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let job = SkillCenter.shared.jobs.first(where: { $0.state == .ready }) { SkillCenter.shared.askForChanges(job.id, feedback: text) }
        }
        listen("reviewnewest") {
            if let job = SkillCenter.shared.jobs.first(where: { $0.state == .ready }) { SkillCenter.shared.review(job.id) }
        }
        listen("jobs") {
            for job in SkillCenter.shared.jobs.prefix(4) {
                log("job \(job.id) \(job.state.rawValue) rev=\(job.pageRevision ?? 0) sketch=\(job.sketch?.title ?? "-") q=\(job.question?.text ?? "-") \(job.question?.options ?? []) status=\(job.status)")
            }
        }
        listen("searchsettings") {
            SettingsView.startPage = "Search"
            let number = (NSApp.delegate as? AppDelegate)?.showSettingsForDebug() ?? 0
            try? String(number).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        // Writes the number of the window whose title is in type.txt, for screencapture -l.
        listen("windownamed") {
            let title = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let number = NSApp.windows.first { $0.isVisible && $0.title == title }?.windowNumber ?? 0
            try? String(number).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        listen("actions") { launcher.showActions() }
        // Chooses the action whose title starts with the text in type.txt.
        listen("action") {
            let title = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            ActionMenu.shared.choose(titled: title)
        }
        listen("welcome") {
            (NSApp.delegate as? AppDelegate)?.showWelcome()
            try? String(WelcomeWindowController.shared.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        // Every row for each line of type.txt, written to the log.
        listen("rows") {
            let text = (try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? ""
            for line in text.split(whereSeparator: \.isNewline).map(String.init) {
                launcher.simulateTyping(line)
                log("rows “\(line)”: " + launcher.rowTitles.joined(separator: " | ") + " -> " + launcher.selectedTitle)
            }
        }
        listen("toggle") { launcher.toggle() }
        listen("show") { launcher.show() }
        listen("emoji") { launcher.show(.emoji) }
        #if DEBUG
        listen("menumeasure") { MenuReader.measure() }
        #endif
        listen("clips") { launcher.show(.clipboard) }
        // Presses the keys named in type.txt in the launcher: "n o space down cmd-y cmd-delete opt-return esc".
        listen("keys") {
            let text = (try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? ""
            let named: [String: (UInt16, String)] = ["space": (49, " "), "return": (36, "\r"), "esc": (53, "\u{1b}"), "delete": (51, "\u{7f}"),
                                                     "down": (125, "\u{F701}"), "up": (126, "\u{F700}"), "tab": (48, "\t")]
            for token in text.split(whereSeparator: \.isWhitespace).map(String.init) {
                let parts = token.split(separator: "-").map(String.init)
                let flags: NSEvent.ModifierFlags = parts.count == 1 ? [] : parts[0] == "cmd" ? .command : .option
                let (code, characters) = named[parts.last ?? ""] ?? (0, parts.last ?? "")
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: launcher.windowNumber, context: nil, characters: characters,
                                                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) { NSApp.sendEvent(event) }
            }
            log("keys “\(text)”: " + launcher.clipState + " " + launcher.editState)
        }
        listen("clipsettings") {
            SettingsView.startPage = "Clipboard"
            let number = (NSApp.delegate as? AppDelegate)?.showSettingsForDebug() ?? 0
            try? String(number).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        listen("tone") { launcher.chooseTone() }
        listen("right") { launcher.moveInGrid(dx: 1, dy: 0) }
        listen("down") { launcher.moveInGrid(dx: 0, dy: 1) }
        listen("toast") {
            ToastCenter.shared.show(Toast(title: "Copied 🎉", message: "Press ⌘V to paste it.", duration: 3))
        }
        #if DEBUG
        // The lights, for looking at frames of them. None of these saves anything.
        listen("finishtoast") {
            let toast = ToastCenter.shared.show(Toast(symbol: "checkmark.circle", title: "Done", message: "make test", isFinish: true))
            try? String(toast.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        listen("waittoast") {
            let toast = ToastCenter.shared.show(Toast(symbol: "sparkles", title: "Asking Claude", message: "How tall is Mount Rainier?", isWaiting: true))
            try? String(toast.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { ToastCenter.shared.finish(toast) }
        }
        listen("sweep") {
            let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            AppearanceSweep.around(SettingsWindowController.window) { NSApp.appearance = NSAppearance(named: isDark ? .aqua : .darkAqua) }
        }
        #endif
        // Where a picked emoji would fly to, and how long the app in front took to say.
        listen("caret") {
            guard let app = TextSelection.source else { return log("caret: no app") }
            let start = CACurrentMediaTime()
            InsertionPoint.find(in: app) { caret in
                log(String(format: "caret: %@ %@, %.1f ms", app.localizedName ?? "?", caret.map(NSStringFromRect) ?? "none", (CACurrentMediaTime() - start) * 1000))
            }
        }
        // The flight alone, from the middle of the main display, with nothing pasted.
        listen("fly") {
            guard let app = TextSelection.source, let screen = NSScreen.screens.first?.frame else { return }
            InsertionPoint.find(in: app) { caret in
                let place = NSRect(x: screen.midX - 26, y: screen.midY - 26, width: 52, height: 52)
                let number = caret.map { EmojiLift.fly("🎉", from: place, to: $0) } ?? 0
                try? String(number).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
            }
        }
        listen("pastetest") { Paster.paste("🎉", evenIfNotAllowed: true) }
        listen("clipboard") {
            log("clipboard: " + (NSPasteboard.general.string(forType: .string) ?? "(no text)"))
        }
        listen("hide") { launcher.hide() }
        listen("type") {
            let text = (try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? ""
            launcher.simulateTyping(text.trimmingCharacters(in: .newlines))
        }
        // Clicks an example on the What It Does page: the text in type.txt, or the emoji picker when it's empty.
        listen("example") {
            let text = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .newlines)
            launcher.showExample(text.isEmpty ? nil : text)
        }
        listen("window") {
            try? String(launcher.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        listen("homesettings") {
            let number = (NSApp.delegate as? AppDelegate)?.showSettingsForDebug(home: true) ?? 0
            try? String(number).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        listen("settings") {
            let number = (NSApp.delegate as? AppDelegate)?.showSettingsForDebug() ?? 0
            try? String(number).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        // The build loop, for checking it without a keyboard.
        listen("ask") {
            let text = (try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? ""
            SkillCenter.shared.build(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        // Runs a harmless stand-in skill from the debug folder, with the
        // minutes in type.txt, to check countdowns, Cancel and results.
        listen("runtest") {
            let minutes = (try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "10"
            if case .success(let skill) = SkillStore.read(folder.appendingPathComponent("test-skill.quicklyskill")) {
                SkillCenter.shared.run(skill, arguments: ["minutes": .string(minutes)])
            }
        }
        // Shows the states named in type.txt in the launcher's logo: "building waiting".
        listen("light") {
            let words = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").split(whereSeparator: \.isWhitespace)
            launcher.showStatus(StatusLight(listening: words.contains("listening"), broken: words.contains("broken"),
                                            countdown: words.contains("countdown") ? 0.65 : nil,
                                            building: words.contains("building"), waiting: words.contains("waiting")))
        }
        listen("statusframe") {
            let frame = (NSApp.delegate as? AppDelegate)?.statusItemFrame ?? .zero
            let height = NSScreen.screens.first?.frame.height ?? 0
            let text = "\(Int(frame.minX)) \(Int(height - frame.maxY)) \(Int(frame.width)) \(Int(frame.height))"
            try? text.write(to: folder.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
        }
        listen("readytoast") {
            if let job = SkillCenter.shared.waiting.first { SkillCenter.shared.announceReady(job.id, title: job.title ?? job.request) }
        }
        // Routes the text in type.txt and logs what the router decided, without acting on it.
        listen("route") {
            let text = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                let started = Date()
                let routed = await SkillCenter.shared.route(text)
                log(String(format: "route: “%@” -> %@ in %.2f s", text, String(describing: routed), Date().timeIntervalSince(started)))
            }
        }
        // Opens the skill folder named in type.txt as a panel, without saving it. For test pages only.
        listen("panelopen") {
            let path = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard case .success(let skill) = SkillStore.read(URL(fileURLWithPath: path)), skill.id.hasPrefix("test-"),
                  case .success(let arguments) = skill.manifest.validate([:]) else { return log("panelopen: not a test panel skill") }
            let session = PanelHost.shared.open(skill, arguments: arguments)
            try? String(session.window?.windowNumber ?? 0).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        // Loads it out of sight and logs script errors and blocked loads.
        listen("panelcheck") {
            let path = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard case .success(let skill) = SkillStore.read(URL(fileURLWithPath: path)),
                  case .success(let arguments) = skill.manifest.validate([:]) else { return log("panelcheck: can't read it") }
            Task {
                let found = await PanelHost.check(skill, arguments: arguments, seconds: 3)
                log("panelcheck errors=\(found.errors) blocked=\(found.blocked)")
            }
        }
        listen("panelstate") {
            try? String(PanelHost.shared.open.last?.window?.windowNumber ?? 0).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
            let panels = PanelHost.shared.open.map { "\($0.skill.id) key=\($0.window?.isKeyWindow ?? false) frame=\($0.window?.frame ?? .zero) errors=\($0.errors) blocked=\($0.blocked)" }
            log("panels: \(panels) frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")")
        }
        listen("panelclose") { PanelHost.shared.closeAll() }
        // Speak without VoiceOver running, and write what was said to the log.
        listen("axon") {
            Spoken.isTesting = true
            Spoken.log = { log($0) }
        }
        // What an assistive app finds in the launcher: each element's role, name, place and state.
        listen("axdump") {
            guard let window = NSApp.window(withWindowNumber: launcher.windowNumber) else { return }
            var lines: [String] = []
            @MainActor func walk(_ element: Any, depth: Int) {
                // A control answers through its cell.
                let element: Any = (element as? NSControl)?.cell ?? element
                guard depth < 8, let object = element as? NSObject, let item = object as? NSAccessibilityProtocol else { return }
                if item.isAccessibilityElement() || object is DrawnElement {
                    let frame = item.accessibilityFrame()
                    lines.append(String(repeating: "  ", count: depth) + "\(item.accessibilityRole()?.rawValue ?? "?") “\(item.accessibilityLabel() ?? "")”"
                        + (item.isAccessibilitySelected() ? " selected" : "") + " \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))")
                }
                for child in item.accessibilityChildren() ?? [] { walk(child, depth: depth + 1) }
            }
            if let content = window.contentView { walk(content, depth: 0) }
            let frame = window.frame
            log("ax: window \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))\n" + lines.joined(separator: "\n"))
        }
        // Presses the selected row the way Voice Control or VoiceOver would.
        listen("axpress") {
            guard let window = NSApp.window(withWindowNumber: launcher.windowNumber) else { return }
            func find(_ element: Any, depth: Int) -> DrawnElement? {
                if let drawn = element as? DrawnElement { return drawn.isAccessibilitySelected() ? drawn : nil }
                guard depth < 8, let item = element as? NSAccessibilityProtocol else { return nil }
                for child in item.accessibilityChildren() ?? [] { if let found = find(child, depth: depth + 1) { return found } }
                return nil
            }
            if let content = window.contentView, let element = find(content, depth: 0) {
                log("ax press: \(element.accessibilityLabel() ?? "") -> \(element.accessibilityPerformPress())")
            }
        }
        listen("frontwindow") {
            let ours = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.map { "\($0.title) key=\($0.isKeyWindow)" }
            log("windows: \(ours) active=\(NSApp.isActive) frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")")
        }
        listen("activity") { SkillsBrowserController.shared.showActivity() }
        listen("browser") {
            SkillsBrowserController.shared.show()
            try? String(SkillsBrowserController.shared.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        // Opens the import card for the file or folder named in type.txt.
        listen("import") {
            let path = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            ReviewWindowController.shared.show(importing: URL(fileURLWithPath: path))
        }
        listen("importadd") { ReviewWindowController.shared.addImport(replacing: false) }
        // Sends the keys named in type.txt to the review card: "right tab 2 5 cmd-t cmd-d esc".
        listen("cardkeys") {
            let text = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "")
            let codes: [String: UInt16] = ["right": 124, "left": 123, "tab": 48, "esc": 53, "return": 36, "space": 49]
            for token in text.split(separator: " ").map(String.init) {
                var flags: NSEvent.ModifierFlags = []
                var key = token
                if token.hasPrefix("shift-cmd-") { flags = [.command, .shift]; key = String(token.dropFirst(10)) }
                if token.hasPrefix("cmd-") { flags = .command; key = String(token.dropFirst(4)) }
                let characters = codes[key] == nil ? key : key == "tab" ? "\t" : key == "return" ? "\r" : key == "space" ? " " : key == "esc" ? "\u{1b}" : key == "right" ? "\u{F703}" : "\u{F702}"
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: ReviewWindowController.shared.windowNumber, context: nil, characters: characters,
                                                   charactersIgnoringModifiers: characters, isARepeat: false, keyCode: codes[key] ?? 0) else { continue }
                NSApp.sendEvent(event)
            }
        }
        listen("reviewwindow") {
            try? String(ReviewWindowController.shared.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
            let window = NSApp.windows.first { $0.windowNumber == ReviewWindowController.shared.windowNumber }
            log("card key=\(window?.isKeyWindow ?? false) active=\(NSApp.isActive) responder=\(String(describing: window?.firstResponder).prefix(60))")
        }
        listen("toastdismiss") { ToastCenter.shared.dismissNewest() }
        // Trusts and runs the stand-in skill, as a confident match would.
        listen("trusttest") {
            if case .success(let skill) = SkillStore.read(folder.appendingPathComponent("test-skill.quicklyskill")) {
                SkillCenter.shared.setTrusted(true, skill)
                let started = SkillCenter.shared.runIfTrusted(skill, arguments: ["minutes": .integer(10)], confidence: 0.95)
                log("trusttest: started \(started), trusted \(SkillCenter.shared.isTrusted(skill))")
            }
        }
        // Runs the saved skill named in type.txt with its defaults. Only for harmless test skills.
        listen("runskill") {
            let id = ((try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            SkillCenter.shared.reloadSkills()
            if id.hasPrefix("test-"), let skill = SkillCenter.shared.skills.first(where: { $0.id == id }) { SkillCenter.shared.run(skill, arguments: [:]) }
        }
        listen("toastaction") { ToastCenter.shared.performAction() }
        listen("review") {
            if let job = SkillCenter.shared.waiting.first { SkillCenter.shared.review(job.id) }
            try? String(ReviewWindowController.shared.windowNumber).write(to: folder.appendingPathComponent("window.txt"), atomically: true, encoding: .utf8)
        }
        listen("reviewrun") { ReviewWindowController.shared.run() }
        listen("reviewsave") { ReviewWindowController.shared.save() }
        listen("reviewclose") { ReviewWindowController.shared.cancel() }
        listen("cancelruns") { for run in SkillCenter.shared.running { SkillCenter.shared.cancelRun(run.id) } }
        listen("skills") {
            let center = SkillCenter.shared
            log("skills: " + center.skills.map(\.id).joined(separator: ",") + " | jobs: "
                + center.jobs.prefix(5).map { "\($0.state.rawValue) \($0.progress) denials=\($0.denials.count) cost=\($0.costUSD) \($0.failure ?? "")" }.joined(separator: "; ")
                + " | running: " + center.running.map { "\($0.summary) \($0.countdown ?? "-")" }.joined(separator: "; ")
                + " | history: " + center.history.prefix(3).map { "\($0.succeeded) \($0.message) \($0.code ?? "")" }.joined(separator: "; "))
        }
        listen("access") {
            log("access: post events \(CGPreflightPostEventAccess()), accessibility \(AXIsProcessTrusted()), listen \(CGPreflightListenEventAccess()), clipboard \(NSPasteboard.general.accessBehavior.rawValue)")
        }
        listen("check") {
            Task {
                let outcome = ClaudeService.describe(await ClaudeService.shared.check())
                log("check: " + outcome.title + " | " + outcome.message.replacingOccurrences(of: "\n", with: " "))
            }
        }
        listen("pick") { launcher.pickSelection() }
        // "next"/"previous" browse suggestions, "tab"/"right" take one, "up"/"down" adjust a value.
        listen("fieldkey") {
            let key = (try? String(contentsOf: folder.appendingPathComponent("type.txt"), encoding: .utf8)) ?? ""
            launcher.debugField(key.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        listen("stage") { Stage.toggle() }
        listen("stagetop") { Stage.toggle(atTop: true) }
        listen("bench") { Benchmark.run(launcher: launcher) }
    }

    static func logIfInstalled(_ line: String) { if isInstalled { log(line) } }

    static func log(_ line: String) {
        let url = folder.appendingPathComponent("perf.log")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    private static func listen(_ name: String, _ action: @escaping @MainActor () -> Void) {
        var token: Int32 = 0
        notify_register_dispatch("me.birchtree.Quickly.debug." + name, &token, .main) { _ in
            MainActor.assumeIsolated(action)
        }
        tokens.append(token)
    }
}

/// Opens and closes the launcher and types a set of queries, then writes the
/// timings to debug/bench.txt.
enum Benchmark {
    static let queries = ["s", "sa", "saf", "safari", "vsc", "term", "sys set", "blue", "displ", "xc", "mes", "42*1.08",
                          "5 km in mi", "shut down my computer in 40 minutes", "zzzz"]

    static let emojiQueries = ["p", "pa", "par", "part", "party", "heart", "smile", "flag", "thumbs up", "s", "", "zzzz"]

    static func run(launcher: LauncherController) {
        Perf.shared.reset()
        UsageStore.shared.paused = true
        var round = 0
        func next() {
            guard round < 40 else { return finish(launcher: launcher) }
            round += 1
            // Thirty rounds as the launcher, then ten as the emoji picker.
            let asEmoji = round > 30
            launcher.show(asEmoji ? .emoji : .launcher, at: CACurrentMediaTime())
            // Let the frame land, type, then close and go again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                for query in asEmoji ? emojiQueries : queries { launcher.simulateTyping(query) }
                launcher.hide()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: next)
            }
        }
        next()
    }

    private static func finish(launcher: LauncherController) {
        let show = Perf.shared.showSamples, search = Perf.shared.searchSamples, emoji = Perf.shared.emojiSamples
        let report = String(format: """
        show (hotkey handler to first frame on the display), %d runs
          median %.1f ms   p95 %.1f ms   max %.1f ms
        search (query to rows drawn), %d runs
          median %.3f ms   p95 %.3f ms   max %.3f ms
        emoji (query to grid drawn), %d runs
          median %.3f ms   p95 %.3f ms   max %.3f ms

        """, show.count, Perf.percentile(show, 0.5), Perf.percentile(show, 0.95), show.max() ?? 0,
        search.count, Perf.percentile(search, 0.5), Perf.percentile(search, 0.95), search.max() ?? 0,
        emoji.count, Perf.percentile(emoji, 0.5), Perf.percentile(emoji, 0.95), emoji.max() ?? 0)
        func sample(_ values: [Double]) -> SpeedBudget.Sample { .init(median: Perf.percentile(values, 0.5), p95: Perf.percentile(values, 0.95)) }
        let budget = SpeedBudget(show: sample(show), search: sample(search), emoji: sample(emoji))
        try? (report + "\n" + budget.report).write(to: DebugCommands.folder.appendingPathComponent("bench.txt"), atomically: true, encoding: .utf8)
    }
}

/// A piece of the desktop picture shown behind the launcher, so screenshots
/// show the launcher over the wallpaper and nothing else that's on screen.
/// Its frame goes to debug/stage.txt as "x y width height" in screen pixels
/// from the top left, ready for cropping.
enum Stage {
    private static var window: NSWindow?

    /// A picture to stand in for the whole desktop: its path is the one
    /// line in debug/backdrop.txt.
    private static func backdrop() -> NSImage? {
        guard let path = try? String(contentsOf: DebugCommands.folder.appendingPathComponent("backdrop.txt"), encoding: .utf8) else { return nil }
        return NSImage(contentsOfFile: path.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Fills the screen with the picture, over the menu bar, the Dock and
    /// every window, and just under the launcher, which is raised to match.
    private static func cover(_ screen: NSScreen, with picture: NSImage) {
        let stage = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        stage.level = .screenSaver
        for panel in NSApp.windows where panel.level == .popUpMenu { panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1) }
        stage.isReleasedWhenClosed = false
        stage.ignoresMouseEvents = true
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.contents = picture
        view.layer?.contentsGravity = .resizeAspectFill
        stage.contentView = view
        stage.orderFrontRegardless()
        window = stage
        let scale = screen.backingScaleFactor
        let text = [0, 0, screen.frame.width, screen.frame.height].map { String(Int($0 * scale)) }.joined(separator: " ")
        try? text.write(to: DebugCommands.folder.appendingPathComponent("stage.txt"), atomically: true, encoding: .utf8)
    }

    /// - Parameter atTop: under the menu bar, where toasts appear, instead
    ///   of behind the launcher.
    static func toggle(atTop: Bool = false) {
        if let window {
            window.orderOut(nil)
            self.window = nil
            return
        }
        guard let screen = NSScreen.main else { return }
        if !atTop, let picture = backdrop() { return cover(screen, with: picture) }
        let size = atTop ? NSSize(width: 920, height: 260) : NSSize(width: 920, height: 600)
        let top = atTop ? screen.visibleFrame.maxY : LauncherController.fieldTop(on: screen) + 111
        let frame = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: (top - size.height).rounded(),
                           width: size.width, height: size.height)
        let stage = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        stage.level = .floating
        stage.isReleasedWhenClosed = false
        stage.ignoresMouseEvents = true
        // A stand-in desktop: a gradient with a few shapes on it, so the
        // glass has something to blur.
        let picture = NSImageView(frame: NSRect(origin: .zero, size: size))
        picture.image = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.20, blue: 0.42, alpha: 1),
                                NSColor(srgbRed: 0.45, green: 0.33, blue: 0.62, alpha: 1),
                                NSColor(srgbRed: 0.93, green: 0.58, blue: 0.45, alpha: 1)])?.draw(in: rect, angle: -35)
            let shapes: [(NSRect, NSColor)] = [
                (NSRect(x: 90, y: rect.height - 300, width: 260, height: 260), NSColor(srgbRed: 0.98, green: 0.78, blue: 0.42, alpha: 0.85)),
                (NSRect(x: 560, y: rect.height - 540, width: 320, height: 320), NSColor(srgbRed: 0.30, green: 0.72, blue: 0.78, alpha: 0.8)),
                (NSRect(x: 380, y: rect.height - 220, width: 150, height: 150), NSColor(srgbRed: 0.96, green: 0.42, blue: 0.52, alpha: 0.85)),
            ]
            for (frame, color) in shapes {
                color.setFill()
                NSBezierPath(ovalIn: frame).fill()
            }
            return true
        }
        stage.contentView = picture
        stage.orderFrontRegardless()
        window = stage
        let scale = screen.backingScaleFactor
        let text = [frame.minX - screen.frame.minX, screen.frame.maxY - frame.maxY, frame.width, frame.height]
            .map { String(Int($0 * scale)) }.joined(separator: " ")
        try? text.write(to: DebugCommands.folder.appendingPathComponent("stage.txt"), atomically: true, encoding: .utf8)
    }
}

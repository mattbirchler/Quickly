import AppKit
import QuicklyKit
import SwiftUI
import WebKit

/// The window a panel skill lives in: borderless, floating, on every
/// Space, and it doesn't take focus when it opens.
final class SkillPanelWindow: NSPanel {
    var onCloseKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func isCloseKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        return (event.keyCode == 53 && flags.isEmpty) || (event.keyCode == 13 && flags == .command)
    }

    // Escape and Command-W close the focused panel, whatever the page does with keys.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, isCloseKey(event) {
            onCloseKey?()
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isCloseKey(event) {
            onCloseKey?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Remembers the click that started a drag, so the window can follow it.
final class PanelWebView: WKWebView {
    var lastMouseDown: NSEvent?

    override func mouseDown(with event: NSEvent) {
        lastMouseDown = event
        super.mouseDown(with: event)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One loaded page: a panel on screen, the review card's preview, or the
/// out-of-sight check after a build. Owns the web view, serves the skill's
/// files to it, and answers the page's calls.
final class PanelSession: NSObject, WKURLSchemeHandler, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    enum Mode { case live, temporary, preview, check, widget }

    let id = UUID().uuidString.lowercased()
    let skill: Skill
    let arguments: [String: SkillValue]
    let mode: Mode
    let started = Date()
    var startedByItself = false
    /// The files as they were when this run was approved. Later edits on disk don't reach an open panel.
    private let files: [String: Data]
    private(set) var webView: PanelWebView!
    private(set) var window: SkillPanelWindow?
    private(set) var errors: [String] = []
    /// Loads the page's own rules stopped: a website, a local file.
    private(set) var blocked: [String] = []
    private var scratchStorage: [String: String] = [:]
    private var runs: [SkillRun] = []
    private(set) var isFinished = false
    let apiVersion: String
    private var pendingRequests = 0
    private var totalRequests = 0
    private(set) var snapshot: WidgetSnapshot?
    private(set) var requestError: String?
    var widgetReview: WidgetReview?
    var onSnapshot: ((WidgetSnapshot) -> Void)?
    var onFinish: ((PanelSession, SkillOutcome) -> Void)?
    var onError: ((String) -> Void)?

    var privateInput = false
    var summary: String { privateInput ? skill.manifest.title : skill.manifest.summary(for: arguments) }

    init(skill: Skill, arguments: [String: SkillValue], mode: Mode) {
        self.skill = skill
        self.arguments = arguments
        self.mode = mode
        files = skill.files
        apiVersion = SkillCenter.fingerprint(of: skill)
        super.init()

        let configuration = WKWebViewConfiguration()
        // Nothing the page stores outlives it: no cookies, cache or local storage.
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(self, forURLScheme: PanelKit.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.addUserScript(WKUserScript(
            source: PanelKit.bridge(arguments: arguments, isPreview: mode == .preview || mode == .check, isWidget: mode == .widget, temporary: mode == .temporary), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: PanelKit.handlerName)
        let size = Self.size(for: skill.manifest)
        webView = PanelWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.setValue(false, forKey: "drawsBackground")
    }

    static func size(for manifest: SkillManifest) -> NSSize {
        NSSize(width: manifest.panel?.width ?? 240, height: manifest.panel?.height ?? 140)
    }

    func load() {
        Task {
            if let rules = await PanelRules.list(allowing: skill.manifest.network ?? []) {
                webView.configuration.userContentController.add(rules)
            }
            guard !isFinished else { return }
            webView.load(URLRequest(url: PanelKit.url(for: skill.id, file: skill.manifest.entry)))
        }
    }

    // MARK: Serving the skill's own files

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.host == skill.id else {
            task.didFailWithError(URLError(.unsupportedURL))
            return
        }
        var name = String(url.path.dropFirst())
        if name.isEmpty { name = skill.manifest.entry }
        var data: Data
        if let font = InstrumentSans.fontData(for: name) {
            data = font
        } else if !name.contains("/"), !name.hasPrefix("."), let file = files[name] {
            data = file
        } else {
            blocked.append(url.absoluteString)
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let policy = PanelKit.contentSecurityPolicy(network: skill.manifest.network ?? [])
        if name == skill.manifest.entry {
            // The policy goes in the page as well as on the response, so it holds however the page is read.
            data = Data("<meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\">\n\(PanelKit.typography)\n".utf8) + data
        }
        let type = PanelKit.mimeType(for: name)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": type.hasPrefix("text/") || type == "application/json" ? type + "; charset=utf-8" : type,
            "Content-Length": String(data.count),
            "Content-Security-Policy": policy,
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
        ])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    // MARK: Staying put

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // The one page this panel may show is its own entry. No links out, no frames.
        let entry = PanelKit.url(for: skill.id, file: skill.manifest.entry)
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url,
              url.scheme == entry.scheme, url.host == entry.host, url.path == entry.path else {
            if let url = action.request.url { blocked.append(url.absoluteString) }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { blocked.append(url.absoluteString) }
        return nil
    }

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision {
        .deny
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        report("The page didn't load: \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        report("The page stopped responding.")
    }

    // MARK: The bridge

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let name = body["name"] as? String else {
            return (nil, "Not understood")
        }
        guard !isFinished else { return (nil, "Panel closed") }
        switch name {
        case "request":
            guard pendingRequests < 6, totalRequests < (mode == .widget ? 12 : 200) else {
                return (nil, "Request limit reached")
            }
            totalRequests += 1
            pendingRequests += 1
            defer { pendingRequests -= 1 }
            do { return (try await Connections.shared.send(body, from: self), nil) }
            catch {
                // A panel can recover from an optional request failure and still
                // publish a useful snapshot. Only uncaught errors end a refresh.
                requestError = error.localizedDescription
                return (nil, error.localizedDescription)
            }
        case "widget":
            guard let text = body["snapshot"] as? String else { return (nil, "Missing snapshot") }
            do {
                let value = try WidgetSnapshot(json: text)
                snapshot = value
                onSnapshot?(value)
                return (nil, nil)
            } catch { return (nil, error.localizedDescription) }
        case "options":
            // Only a run against the real account says what the real values are.
            guard mode == .live || mode == .widget, let parameter = body["parameter"] as? String,
                  let text = body["values"] as? String, let raw = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
                  let values = KnownValues.sanitize(raw, parameter: parameter, in: skill.manifest) else {
                return (nil, mode == .live || mode == .widget ? "quickly.options takes a declared text parameter and a list" : nil)
            }
            SkillCenter.shared.setKnownValues(values, parameter: parameter, for: skill.id)
            return (nil, nil)
        case "pinWidget":
            guard mode == .live, snapshot != nil, window != nil else { return (nil, "No live widget") }
            SkillWidgets.shared.confirmPin(self)
            return (nil, nil)
        case "close":
            var outcome = SkillOutcome(succeeded: true, message: "")
            if let text = body["result"] as? String, let result = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
                outcome.succeeded = (result["status"] as? String ?? "ok") == "ok"
                outcome.message = String((result["message"] as? String ?? "").prefix(200))
                outcome.detail = (result["detail"] as? String).map { String($0.prefix(2000)) }
                if !outcome.succeeded {
                    outcome.code = .failed
                    if outcome.message.isEmpty { outcome.message = SkillOutcome.genericFailure }
                }
            }
            if mode == .live || mode == .temporary { finish(outcome) }
            return (nil, nil)
        case "resize":
            guard mode == .live, let window, let width = body["width"] as? Double, let height = body["height"] as? Double,
                  width.isFinite, height.isFinite else { return (nil, nil) }
            let limit = (window.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1200, height: 900)
            let size = NSSize(width: min(max(width, 80), min(1200, limit.width)), height: min(max(height, 40), min(900, limit.height)))
            // The top edge stays where it is.
            window.setFrame(NSRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: size.width, height: size.height), display: true)
            return (nil, nil)
        case "notify":
            guard mode == .live || mode == .temporary, let text = body["message"] as? String else { return (nil, nil) }
            ToastCenter.shared.show(Toast(symbol: "bell.fill", title: String(text.prefix(120)), message: skill.manifest.title))
            // Only a plain sound name reaches NSSound, which looks in the system's sound folders.
            if let sound = body["sound"] as? String, sound.range(of: "^[A-Za-z]{1,24}$", options: .regularExpression) != nil {
                NSSound(named: NSSound.Name(sound))?.play()
            }
            return (nil, nil)
        case "get":
            guard let key = body["key"] as? String else { return (nil, "A key is needed") }
            return (storage()[key], nil)
        case "set":
            guard let key = body["key"] as? String, let value = body["value"] as? String else { return (nil, "A key and a value are needed") }
            var stored = storage()
            stored[key] = value
            let size = stored.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count }
            guard size <= PanelKit.maxStorageBytes else { return (nil, "A skill can save 64 KB at most") }
            if mode == .live {
                try? FileManager.default.createDirectory(at: PanelHost.storageFolder, withIntermediateDirectories: true)
                try? JSONEncoder().encode(stored).write(to: storageFile, options: .atomic)
            } else {
                scratchStorage = stored
            }
            return (nil, nil)
        case "run":
            return (await runScript(action: body["action"] as? String ?? "", data: body["data"] as? String ?? "null"), nil)
        case "error":
            let place = (body["where"] as? String).flatMap { $0.isEmpty || $0 == ":0" ? nil : " (\($0))" } ?? ""
            report(String(((body["message"] as? String ?? "Script error") + place).prefix(500)))
            return (nil, nil)
        case "blocked":
            if let what = body["what"] as? String { blocked.append(String(what.prefix(300))) }
            return (nil, nil)
        case "drag":
            if mode == .live || mode == .temporary, let window, let event = webView.lastMouseDown, NSEvent.pressedMouseButtons & 1 == 1 { window.performDrag(with: event) }
            return (nil, nil)
        default:
            return (nil, "quickly.\(name) isn't something a panel can do")
        }
    }

    private var storageFile: URL { PanelHost.storageFolder.appendingPathComponent(skill.id + ".json") }

    private func storage() -> [String: String] {
        if mode == .temporary { return scratchStorage }
        if mode != .live, !scratchStorage.isEmpty { return scratchStorage }
        return (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: storageFile))) ?? [:]
    }

    /// quickly.run: the skill's own run.zsh and nothing else. The page
    /// chooses an action name and data, which reach the script as
    /// environment variables, never as script text.
    private func runScript(action: String, data: String) async -> String {
        func reply(_ status: String, _ message: String, detail: String? = nil) -> String {
            var body: [String: String] = ["status": status, "message": message]
            if let detail { body["detail"] = detail }
            return String(decoding: (try? JSONEncoder().encode(body)) ?? Data("{}".utf8), as: UTF8.self)
        }
        guard mode == .live else { return reply("error", "Nothing runs in the preview.") }
        guard let script = skill.panelScript else { return reply("error", "This skill has no run.zsh.") }
        guard action.utf8.count <= 64, data.utf8.count <= 64 * 1024 else { return reply("error", "That's too much to pass to the script.") }
        guard runs.count < 4 else { return reply("error", "Too many actions are running at once.") }
        let center = SkillCenter.shared
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<SkillOutcome, Never>) in
            let run = SkillRun(skill: script, arguments: arguments, helpers: center.helpers, scratch: center.scratch,
                               extraEnvironment: ["QUICKLY_ACTION": action, "QUICKLY_DATA": data],
                               onEvent: { _ in }, completion: { continuation.resume(returning: $0) })
            runs.append(run)
        }
        runs.removeAll { !$0.isRunning }
        return reply(outcome.succeeded ? "ok" : "error", outcome.message, detail: outcome.detail)
    }

    private func report(_ error: String) {
        errors.append(error)
        onError?(error)
        // A page that throws has failed, the same as a script that exits with an error.
        if mode == .live || mode == .temporary {
            finish(SkillOutcome(succeeded: false, message: "The panel hit an error.", code: .failed, detail: errors.joined(separator: "\n"), fixableBy: "skill"))
        }
    }

    // MARK: On screen

    func show() {
        let manifest = skill.manifest
        let size = Self.size(for: manifest)
        let window = SkillPanelWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isMovable = true
        window.hasShadow = manifest.panel?.transparent != true
        window.onCloseKey = { [weak self] in self?.finish(SkillOutcome(succeeded: true, message: "")) }
        window.delegate = self
        window.setAccessibilityTitle(manifest.title)
        webView.autoresizingMask = [.width, .height]
        if manifest.panel?.transparent != true {
            webView.wantsLayer = true
            webView.layer?.cornerRadius = 14
            webView.layer?.masksToBounds = true
        }
        window.contentView = webView
        window.setFrameOrigin(PanelHost.shared.origin(for: self, size: size))
        self.window = window
        load()
        // In front of everything, without becoming the key window: typing carries on in the app in front.
        window.orderFrontRegardless()
    }

    func windowDidMove(_ notification: Notification) {
        guard mode == .live, let window else { return }
        UserDefaults.standard.set([window.frame.minX, window.frame.maxY], forKey: PanelHost.placeKey(skill.id))
    }

    /// Ends the run: the window goes, the page's scripts stop, and the
    /// result is recorded.
    func finish(_ outcome: SkillOutcome) {
        guard !isFinished else { return }
        isFinished = true
        var outcome = outcome
        outcome.seconds = Date().timeIntervalSince(started)
        for run in runs { run.cancelNow() }
        tearDown()
        onFinish?(self, outcome)
    }

    func tearDown() {
        isFinished = true
        onSnapshot = nil
        onError = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.configuration.userContentController.removeAllUserScripts()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }
}

/// Rules compiled into WebKit that stop a page loading anything from the
/// web or the disk, on top of the page's own policy.
enum PanelRules {
    private static var cache: [String: WKContentRuleList] = [:]

    static func list(allowing domains: [String]) async -> WKContentRuleList? {
        let key = domains.sorted().joined(separator: ",")
        if let cached = cache[key] { return cached }
        // WebKit content blockers don't support regular expression alternation.
        var rules: [[String: Any]] = ["https?", "wss?", "ftp", "file"].map { scheme in
            ["trigger": ["url-filter": "^" + scheme + ":"], "action": ["type": "block"]]
        }
        for domain in domains {
            let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
            rules.append(["trigger": ["url-filter": "^https://\(escaped)[/:]"], "action": ["type": "ignore-previous-rules"]])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let list = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "quickly-panel-" + (key.isEmpty ? "none" : key), encodedContentRuleList: String(decoding: data, as: UTF8.self)) else { return nil }
        cache[key] = list
        return list
    }
}

/// Owns the open panels.
final class PanelHost {
    static let shared = PanelHost()
    static var storageFolder: URL { AppDelegate.supportFolder.appendingPathComponent("storage", isDirectory: true) }
    static func placeKey(_ id: String) -> String { "panelPlace." + id }

    private(set) var open: [PanelSession] = []
    var onChange: (() -> Void)?

    @discardableResult
    func open(_ skill: Skill, arguments: [String: SkillValue], startedByItself: Bool = false, privateInput: Bool = false, temporary: Bool = false) -> PanelSession {
        let session = PanelSession(skill: skill, arguments: arguments, mode: temporary ? .temporary : .live)
        session.privateInput = privateInput
        session.startedByItself = startedByItself
        session.onFinish = { [weak self] session, outcome in
            self?.open.removeAll { $0 === session }
            if session.mode == .live { SkillCenter.shared.finishPanel(session, outcome: outcome) }
            else if !outcome.succeeded { ActionList.notify(outcome.message) }
            self?.onChange?()
        }
        open.append(session)
        session.show()
        onChange?()
        return session
    }

    func close(_ id: String) {
        open.first { $0.id == id }?.finish(SkillOutcome(succeeded: true, message: ""))
    }

    func closeAll() {
        for session in open { session.finish(SkillOutcome(succeeded: true, message: "")) }
    }

    /// Where a new panel goes: where this skill's panel was last left, or
    /// the manifest's corner of the screen the pointer is on, 16 points in.
    func origin(for session: PanelSession, size: NSSize) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame.insetBy(dx: 16, dy: 16)
        var origin: NSPoint
        switch session.skill.manifest.panel?.position ?? .topRight {
        case .topLeft: origin = NSPoint(x: area.minX, y: area.maxY - size.height)
        case .topRight: origin = NSPoint(x: area.maxX - size.width, y: area.maxY - size.height)
        case .bottomLeft: origin = NSPoint(x: area.minX, y: area.minY)
        case .bottomRight: origin = NSPoint(x: area.maxX - size.width, y: area.minY)
        case .center: origin = NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        case .nearCursor: origin = NSPoint(x: mouse.x + 12, y: mouse.y - size.height - 12)
        }
        if session.mode == .live, let place = UserDefaults.standard.array(forKey: Self.placeKey(session.skill.id)) as? [Double], place.count == 2 {
            let saved = NSPoint(x: place[0], y: place[1] - size.height)
            // Only if that spot is still on a screen.
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(NSRect(origin: saved, size: size).insetBy(dx: 20, dy: 20)) }) { origin = saved }
        }
        // A second panel in the same spot steps down so both can be seen.
        while open.contains(where: { $0 !== session && $0.window.map { abs($0.frame.minX - origin.x) < 4 && abs($0.frame.maxY - (origin.y + size.height)) < 4 } == true }) {
            origin.y -= size.height + 8
        }
        origin.x = min(max(origin.x, screen.visibleFrame.minX), screen.visibleFrame.maxX - size.width)
        origin.y = min(max(origin.y, screen.visibleFrame.minY), screen.visibleFrame.maxY - size.height)
        return origin
    }

    /// Loads a page out of sight for a moment, with quickly.run switched
    /// off, and returns any script errors. Nothing appears on screen.
    static func check(_ skill: Skill, arguments: [String: SkillValue], seconds: Double = 2) async -> (errors: [String], blocked: [String]) {
        let session = PanelSession(skill: skill, arguments: arguments, mode: .check)
        // A web view only runs its page fully when it's in a window, so this one sits in a window that is never shown.
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: PanelSession.size(for: skill.manifest)),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = session.webView
        session.load()
        try? await Task.sleep(for: .seconds(seconds))
        let found = (session.errors, session.blocked)
        session.tearDown()
        window.contentView = nil
        return found
    }
}

/// The live preview on the review card: the real page with the card's
/// arguments, with quickly.run switched off.
struct PanelPreview: NSViewRepresentable {
    let skill: Skill
    let arguments: [String: SkillValue]
    /// Goes up when the page's files change on disk, to load them again.
    var revision = 0

    final class Coordinator {
        var session: PanelSession?
        var shown: [String: SkillValue]?
        var revision = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let holder = NSView()
        holder.wantsLayer = true
        return holder
    }

    func updateNSView(_ holder: NSView, context: Context) {
        guard context.coordinator.shown != arguments || context.coordinator.revision != revision else { return }
        context.coordinator.shown = arguments
        context.coordinator.revision = revision
        context.coordinator.session?.tearDown()
        holder.subviews.forEach { $0.removeFromSuperview() }
        let session = PanelSession(skill: skill, arguments: arguments, mode: .preview)
        session.webView.frame = holder.bounds
        session.webView.autoresizingMask = [.width, .height]
        holder.addSubview(session.webView)
        session.load()
        context.coordinator.session = session
    }

    static func dismantleNSView(_ holder: NSView, coordinator: Coordinator) {
        coordinator.session?.tearDown()
    }
}

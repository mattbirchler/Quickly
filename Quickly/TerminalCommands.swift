import AppKit
import Observation
import QuicklyKit
import SwiftUI

/// An app that can be handed a command, with the script that does it.
struct TerminalApp: Identifiable, Equatable {
    /// The bundle identifier.
    let id: String
    let name: String
    let path: String?

    fileprivate static let known = [("com.superlogical.rex", "Rex"), ("com.googlecode.iterm2", "iTerm"), ("com.apple.Terminal", "Terminal")]

    /// The folder and the command arrive as arguments, never as script text.
    fileprivate var script: String {
        let app = (path ?? name).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let body = switch id {
        case "com.superlogical.rex": "run command (item 2 of argv) at (item 1 of argv)"
        case "com.googlecode.iterm2": "set w to (create window with default profile)\ntell current session of w to write text (item 2 of argv)"
        default: "do script (item 2 of argv)"
        }
        return "on run argv\ntell application \"\(app)\"\n\(body)\nactivate\nend tell\nend run"
    }
}

/// The terminal apps on this Mac and the one commands go to.
@Observable final class TerminalStore {
    static let shared = TerminalStore()
    private static let key = "terminalApp"
    private(set) var installed = [TerminalApp(id: "com.apple.Terminal", name: "Terminal", path: nil)]
    private var chosen = UserDefaults.standard.string(forKey: key)

    /// The user's choice, or else the first one found: somebody who
    /// installed another terminal probably wants it.
    var current: TerminalApp { installed.first { $0.id == chosen } ?? installed[0] }

    func choose(_ id: String) {
        chosen = id
        UserDefaults.standard.set(id, forKey: Self.key)
    }

    /// Reads the disk, so it's never called while typing.
    func refresh() {
        installed = TerminalApp.known.compactMap { id, name in
            // Two copies can share an identifier, and an older one may not
            // take scripts. Address the app by its path.
            let copies = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)
            guard let url = copies.first(where: { Bundle(url: $0)?.object(forInfoDictionaryKey: "NSAppleScriptEnabled") as? Bool == true
                || Bundle(url: $0)?.object(forInfoDictionaryKey: "OSAScriptingDefinition") != nil }) else { return nil }
            return TerminalApp(id: id, name: name, path: url.path)
        }
        if installed.isEmpty { installed = [TerminalApp(id: "com.apple.Terminal", name: "Terminal", path: nil)] }
        IconCache.shared.warm(installed.compactMap(\.path))
    }

    func open(_ command: String) {
        let app = current
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", app.script, NSHomeDirectory(), command]
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        process.terminationHandler = { process in
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            guard process.terminationStatus != 0 else { return }
            Task { @MainActor in Self.failed(app, text) }
        }
        do { try process.run() } catch { Self.failed(app, error.localizedDescription) }
    }

    private static func failed(_ app: TerminalApp, _ text: String) {
        guard text.contains("-1743") else {
            ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle", title: "Couldn’t open " + app.name,
                                          message: text.trimmingCharacters(in: .whitespacesAndNewlines).shortened(to: 90)))
            return
        }
        ToastCenter.shared.show(Toast(symbol: "lock", title: "Quickly can’t control " + app.name, message: "Allow it under Automation in Privacy & Security.",
                                      duration: 8, action: .init(label: "Open Settings") {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) }
        }))
    }
}

/// Runs "!" commands in the background and reports how they went.
final class CommandCenter {
    static let shared = CommandCenter()

    struct Running: Identifiable {
        let id = UUID()
        let text: String
        fileprivate let run: CommandRun
    }

    private(set) var running: [Running] = []

    func run(_ text: String) {
        let item = Running(text: text, run: CommandRun(text))
        do {
            try item.run.start { outcome in
                Task { @MainActor in CommandCenter.shared.ended(item, outcome) }
            }
        } catch {
            ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle", title: "Couldn’t run the command", message: error.localizedDescription))
            return
        }
        running.append(item)
        // Most are done before this. The rest get a way out.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, running.contains(where: { $0.id == item.id }) else { return }
            ToastCenter.shared.show(Toast(symbol: "terminal", title: "Still running", message: text.shortened(to: 60),
                                          action: .init(label: "Stop") { CommandCenter.shared.stop(item.id) }))
        }
    }

    func stop(_ id: UUID) { running.first { $0.id == id }?.run.stop() }

    /// Quickly is quitting: there's no time to ask nicely.
    func stopAll() { for item in running { item.run.stop(now: true) } }

    private func ended(_ item: Running, _ outcome: CommandRun.Outcome) {
        running.removeAll { $0.id == item.id }
        if DebugCommands.isInstalled { DebugCommands.log("command “\(item.text)” ended with \(outcome.status): \(outcome.output.prefix(200))") }
        let name = item.text.shortened(to: 60)
        if outcome.wasStopped {
            ToastCenter.shared.show(Toast(symbol: "stop.circle", title: "Stopped", message: name))
        } else if outcome.wantedTerminal {
            let app = TerminalStore.shared.current.name
            ToastCenter.shared.show(Toast(symbol: "terminal", title: "This needs a terminal", message: name, duration: 8,
                                          action: .init(label: "Open in " + app) { TerminalStore.shared.open(item.text) }))
        } else if outcome.output.contains("\n") || outcome.output.count > 60 {
            AnswerWindowController.shared.show(command: item.text, output: outcome.output, status: outcome.status)
        } else if outcome.succeeded {
            let output = outcome.output
            ToastCenter.shared.show(Toast(symbol: "checkmark.circle", title: output.isEmpty ? "Done" : output, message: name,
                                          action: output.isEmpty ? nil : .init(label: "Copy") { ActionList.copy(output) }, isFinish: true))
        } else {
            ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle", title: "The command failed",
                                          message: outcome.output.isEmpty ? "\(name) (exit code \(outcome.status))" : outcome.output, duration: 7))
        }
    }
}

struct CommandOutputView: View {
    let command: String
    let output: String
    let status: Int32
    let close: () -> Void
    /// Laying out a very long text takes seconds. The end matters most, and Copy has it all.
    private static let shownLimit = 20_000

    var body: some View {
        let isCut = output.count > Self.shownLimit
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: status == 0 ? "terminal" : "exclamationmark.triangle.fill")
                Text(command).font(.system(size: 14, weight: .semibold, design: .monospaced)).lineLimit(2)
                Spacer(minLength: 8)
                if status != 0 { Text("Exit code \(status)").font(.instrument(size: 12)).foregroundStyle(QuicklyStyle.secondary) }
            }
            ScrollView([.vertical, .horizontal]) {
                Text(isCut ? "…" + output.suffix(Self.shownLimit) : output)
                    .font(.system(size: 12, design: .monospaced)).lineSpacing(2)
                    .textSelection(.enabled).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(14)
            }
            .defaultScrollAnchor(isCut ? .bottomLeading : .topLeading)
            .frame(height: min(400, CGFloat(output.split(separator: "\n", omittingEmptySubsequences: false).count) * 17 + 36))
            .plate(radius: 12)
            HStack {
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { ActionList.copy(output); close() }
                Button("Done", action: close)
                    .buttonStyle(ActionStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 18)
        .frame(width: 640)
        .quicklyWindow()
    }
}

/// Faint squares behind the launcher while it's taking a command. They're
/// densest at the top right and thin out toward the text.
final class PixelBackdrop: NSView {
    static let height: CGFloat = 320
    private static let cell: CGFloat = 8

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        alphaValue = 0
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ on: Bool) {
        layer?.removeAllAnimations()
        guard on else {
            alphaValue = 0
            isHidden = true
            return
        }
        isHidden = false
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return alphaValue = 1 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // The same squares every time: this is a surface, not static.
        var seed: UInt64 = 0x5155_4943
        func random() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(seed >> 40) / CGFloat(1 << 24)
        }
        let columns = Int(bounds.width / Self.cell), rows = Int(bounds.height / Self.cell)
        let ink = QuicklyStyle.text
        for row in 0..<rows {
            for column in 0..<columns {
                let across = CGFloat(column) / CGFloat(columns), down = CGFloat(row) / CGFloat(rows)
                let chance = 0.12 + 0.62 * across * (1 - down * 0.6)
                let drawn = random() < chance, strength = random()
                guard drawn else { continue }
                ink.withAlphaComponent(0.012 + 0.05 * strength * (0.35 + 0.65 * across)).setFill()
                NSRect(x: CGFloat(column) * Self.cell, y: CGFloat(row) * Self.cell, width: Self.cell - 1, height: Self.cell - 1).fill()
            }
        }
    }
}

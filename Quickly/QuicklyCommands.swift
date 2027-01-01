import AppKit
import QuicklyKit

extension LauncherCommand {
    var symbol: String {
        switch self {
        case .quit: "power"
        case .restart: "arrow.clockwise"
        case .checkForUpdates: "arrow.down.circle"
        }
    }

    func perform() {
        if self == .checkForUpdates { return Updates.shared.check() }
        let center = SkillCenter.shared
        if !center.running.isEmpty || !center.building.isEmpty || !CommandCenter.shared.running.isEmpty || !PanelHost.shared.open.isEmpty {
            let alert = NSAlert()
            alert.messageText = rawValue + "?"
            alert.informativeText = "This will stop all running skills, commands, timers and builds, and close any skill panels."
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: rawValue).hasDestructiveAction = true
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        if self == .restart {
            // Wait for normal termination (including hotkey cleanup) before
            // asking Launch Services to reopen this exact bundle. Only the
            // PID and bundle path are supplied, as separate arguments.
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", """
                i=0
                while kill -0 "$1" 2>/dev/null; do
                    i=$((i+1))
                    [ "$i" -lt 150 ] || exit 1
                    sleep 0.1
                done
                exec /usr/bin/open "$2"
                """, "quickly-relaunch", String(getpid()), Bundle.main.bundleURL.path]
            do { try relaunch.run() } catch {
                ToastCenter.shared.show(Toast(symbol: "exclamationmark.triangle", title: "Couldn’t restart Quickly", message: error.localizedDescription))
                return
            }
        }
        NSApp.terminate(nil)
    }
}

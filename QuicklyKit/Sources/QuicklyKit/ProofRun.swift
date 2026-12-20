import Foundation

/// What one trial run in the sandbox said.
public struct ProofResult: Codable, Equatable, Sendable {
    public var succeeded: Bool
    /// What the script reported: "Battery is at 81%".
    public var message: String
    public var seconds: Double

    public init(succeeded: Bool, message: String, seconds: Double) {
        self.succeeded = succeeded
        self.message = message
        self.seconds = seconds
    }
}

/// A trial run for scripts that only look at things: once, before the
/// review, in a sandbox with no network and nowhere to write. It can't
/// prove a script is right, but "ran and printed this" beats reading alone.
public enum ProofSandbox {
    public static let timeoutSeconds = 6

    /// Tools that act on the Mac without writing a file or opening a
    /// socket, so the file and network rules alone wouldn't stop them.
    static let blockedTools = [
        "/usr/bin/open", "/usr/bin/say", "/usr/bin/afplay", "/usr/bin/shortcuts", "/usr/bin/sudo",
        "/usr/bin/pbcopy", "/usr/bin/killall", "/usr/bin/pkill", "/bin/kill", "/usr/bin/defaults", "/usr/bin/pmset",
        "/sbin/shutdown", "/sbin/reboot", "/sbin/halt", "/bin/launchctl", "/usr/sbin/networksetup", "/usr/sbin/diskutil",
        "/usr/bin/tmutil", "/usr/sbin/softwareupdate", "/usr/bin/automator", "/usr/bin/caffeinate", "/usr/sbin/screencapture",
        "/usr/bin/security", "/usr/bin/ssh", "/usr/bin/scp", "/usr/bin/crontab", "/usr/bin/at", "/usr/bin/osacompile",
    ]

    static let blockedServices = [
        "com.apple.pasteboard.1", "com.apple.coreservices.launchservicesd", "com.apple.lsd.mapdb", "com.apple.lsd.open",
        "com.apple.usernotifications.usernotificationservice", "com.apple.audio.audiohald", "com.apple.coreservices.appleevents",
        "com.apple.tccd", "com.apple.tccd.system", "com.apple.securityd", "com.apple.SecurityServer",
    ]

    /// Words in a script that mean a trial run would be the real thing, or
    /// would say nothing useful with the sandbox in the way.
    static let tellingWords = ["open ", "pbcopy", "pbpaste", "say ", "afplay", "shortcuts ", "curl", "defaults write", "sleep ", "sudo",
                               "kill", "rm ", "mv ", "cp ", "mkdir", "touch ", "tee ", "launchctl", "pmset", "networksetup", "diskutil",
                               "screencapture", "security ", "caffeinate", "quickly-event scheduled",
                               // AppleScript that shows something, waits, or talks to another app.
                               "display ", "choose ", "set volume", "beep", "delay ", "tell app", "System Events", "do shell script",
                               "the clipboard", "activate"]

    /// Only the plainest scripts: low risk by the manifest and by the scan,
    /// nothing to wait for, nothing to be granted, nothing from the user's
    /// screen, and none of the words above.
    public static func canProve(_ skill: Skill, risk: RiskReport) -> Bool {
        let manifest = skill.manifest
        // osascript alone reads as "controls other apps" to the scan. With no "tell application" in the
        // script (see the words above) and Apple events shut off in the sandbox, it's only asking macOS a question.
        let plain = risk.level == .low || risk.reasons == ["Controls other apps"]
        guard manifest.runner == .zsh, manifest.risk == .low, plain, !manifest.needsAdmin, manifest.permissions.isEmpty,
              manifest.longRunning == nil, !manifest.requestsContext, !manifest.connected,
              // Finding an app goes through Launch Services, which the sandbox shuts off, so the run would fail for the wrong reason.
              !manifest.parameters.contains(where: { $0.type == .app }) else { return false }
        let code = skill.script.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.joined(separator: "\n")
        return !tellingWords.contains { code.contains($0) }
    }

    /// The sandbox rules. `writable` is the one folder the run may write
    /// in, for its result file and the shell's own temporary files.
    public static func profile(writable: URL) -> String {
        func list(_ items: [String], as kind: String) -> String { items.map { "(\(kind) \"\($0)\")" }.joined(separator: " ") }
        // The sandbox matches real paths, and Foundation hides /private in /var and /tmp, so ask the system.
        let real = realpath(writable.path, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        } ?? writable.path
        let folder = real.replacingOccurrences(of: "\"", with: "")
        return """
        (version 1)
        (allow default)
        (deny network*)
        (deny file-write*)
        (allow file-write* (literal "/dev/null") (literal "/dev/dtracehelper") (subpath "\(folder)"))
        (deny appleevent-send)
        (deny mach-lookup \(list(blockedServices, as: "global-name")))
        (deny process-exec \(list(blockedTools, as: "literal")))
        """
    }

    public static func result(from outcome: SkillOutcome, seconds: Double) -> ProofResult {
        let said = outcome.message == SkillOutcome.genericFailure ? (outcome.detail?.split(separator: "\n").last.map(String.init) ?? "") : outcome.message
        return ProofResult(succeeded: outcome.succeeded, message: String(said.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240)), seconds: seconds)
    }
}

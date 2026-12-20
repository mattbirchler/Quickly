import Foundation

/// What the app itself found in a script, whatever the skill says about itself.
public struct RiskReport: Equatable, Sendable {
    public var level: SkillRisk
    /// Why, in plain words: "Shuts down or restarts this Mac".
    public var reasons: [String]

    public init(level: SkillRisk, reasons: [String]) {
        self.level = level
        self.reasons = reasons
    }
}

public enum SkillValidator {
    private static let patterns: [(level: SkillRisk, pattern: String, reason: String)] = [
        (.high, #"\bsudo\b"#, "Uses sudo"),
        (.high, #"with\s+administrator\s+privileges"#, "Asks for an administrator password"),
        (.high, #"\brm\s+(-\w*\s+)*-\w*[rR]"#, "Deletes whole folders"),
        (.high, #"\b(curl|wget)\b[^\n;]*\|\s*(sudo\s+)?(ba|z|da)?sh\b"#, "Downloads a script and runs it"),
        (.high, #"(^|[\s;&|(`])(shutdown|reboot|halt)\b|\bto\s+(shut\s*down|restart)\b"#, "Shuts down or restarts this Mac"),
        (.high, #"\bdiskutil\s+\w*(erase|partition|delete)|\bmkfs|\bnewfs|\bdd\s+[^\n]*\bof="#, "Erases or rewrites disks"),
        (.high, #">>?\s*/(etc|usr|System|Library|bin|sbin|private|var|Applications)/"#, "Writes outside your home folder"),
        (.high, #"\bcsrutil\b|\bspctl\b|\bnvram\b|\btccutil\b"#, "Changes system security settings"),
        (.high, #"\blaunchctl\s+(load|bootstrap|enable|submit)|Launch(Agents|Daemons)"#, "Installs something that keeps running"),
        (.high, #"\bsecurity\s+(find|dump|delete|add)-\w*(password|keychain|certificate)"#, "Reads or changes the keychain"),
        (.medium, #"\b(curl|wget|nc|ncat|scp|sftp|ssh|rsync|ftp)\b|/dev/tcp/"#, "Uses the network"),
        (.medium, #"\bdefaults\s+(write|delete)\b"#, "Changes settings"),
        (.medium, #"\b(kill|killall|pkill)\b"#, "Ends other processes"),
        (.medium, #"\bto\s+(sleep|log\s*out)\b|\bpmset\b"#, "Puts this Mac to sleep or changes power settings"),
        (.medium, #"\bosascript\b|tell\s+application"#, "Controls other apps"),
        (.medium, #"\bkeystroke\b|\bkey\s+code\b|\bclick\s"#, "Types or clicks for you"),
        (.medium, #"\beval\b|\bbase64\b[^\n|]*(-d|-D|--decode)|\bsource\s+/dev/stdin"#, "Runs text as code"),
        (.medium, #"(^|[\s;&|(`])(rm|rmdir|unlink|trash|srm)\s"#, "Deletes files"),
        (.medium, #"\bchmod\s+-R|\bchown\b"#, "Changes who can read or write files"),
    ]

    /// Looks for the things that make a script dangerous. This is a second
    /// opinion beside the skill's own risk, not a guarantee: a script can
    /// hide what it does, which is why the review always shows the source.
    public static func scan(_ skill: Skill) -> RiskReport {
        if skill.manifest.isPanel {
            // A page can only touch the Mac through its own script, so that is what gets scanned.
            var report = skill.panelScript.map(scan) ?? RiskReport(level: skill.manifest.risk, reasons: [])
            if let requests = skill.manifest.requests, !requests.isEmpty {
                report.level = max(report.level, requests.contains { $0.method != .GET } ? .high : .medium)
                report.reasons.append("Uses " + Set(requests.map(\.connection)).sorted().joined(separator: ", "))
            }
            if let domains = skill.manifest.network, !domains.isEmpty {
                report.level = max(report.level, .medium)
                report.reasons.append("Reaches " + domains.joined(separator: ", "))
            }
            return report
        }
        var level = skill.manifest.risk
        var reasons: [String] = []
        // Comments don't run, so they don't count.
        let code = skill.script.split(separator: "\n", omittingEmptySubsequences: false).map { line -> Substring in
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            return trimmed.hasPrefix("#") || trimmed.hasPrefix("--") ? "" : line
        }.joined(separator: "\n")
        for entry in patterns {
            guard let regex = try? NSRegularExpression(pattern: entry.pattern, options: [.caseInsensitive, .anchorsMatchLines]),
                  regex.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil else { continue }
            level = max(level, entry.level)
            if !reasons.contains(entry.reason) { reasons.append(entry.reason) }
        }
        if skill.manifest.needsAdmin {
            level = .high
            if !reasons.contains("Asks for an administrator password") { reasons.append("Asks for an administrator password") }
        }
        return RiskReport(level: level, reasons: reasons)
    }

    /// Checks the script parses, without running it: `zsh -n`, or compiling
    /// the AppleScript into a scratch file. Nil when it's fine.
    public static func syntaxProblem(of skill: Skill) -> String? {
        if skill.manifest.isPanel {
            if skill.manifest.connected && skill.panelScript != nil { return "Connected panels cannot include run.zsh." }
            // The page itself is checked by loading it, in the app. Here: its script, if it has one.
            return skill.panelScript.flatMap(syntaxProblem)
        }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("quickly-check-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let source = scratch.appendingPathComponent(skill.manifest.entry)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            try Data(skill.script.utf8).write(to: source)
        } catch {
            return "Couldn't write a scratch copy to check: \(error.localizedDescription)"
        }
        let process = Process()
        switch skill.manifest.runner {
        case .zsh:
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", "-n", source.path]
        case .applescript:
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            process.arguments = ["-o", scratch.appendingPathComponent("check.scpt").path, source.path]
        case .panel:
            return nil
        }
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        // waitUntilExit runs the run loop while it waits. On the main thread that lets other work start
        // in the middle of whoever called this, so wait on a semaphore instead.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return "Couldn't run the syntax check: \(error.localizedDescription)" }
        let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        exited.wait()
        guard process.terminationStatus != 0 else { return nil }
        let message = output.replacingOccurrences(of: source.path, with: skill.manifest.entry).trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "The script doesn't parse." : message
    }
}

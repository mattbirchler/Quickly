import Darwin
import Foundation

/// What a run reported, read from its result file (contract 1).
public struct SkillOutcome: Equatable, Sendable {
    public enum Code: String, Sendable {
        case badInput = "bad_input"
        case permissionDenied = "permission_denied"
        case missingDependency = "missing_dependency"
        case unsupportedOS = "unsupported_os"
        case timeout, cancelled, failed
    }

    public static let genericFailure = "It didn’t work."

    public var succeeded: Bool
    public var message: String
    public var code: Code?
    public var detail: String?
    /// "user", "skill" or "unknown".
    public var fixableBy: String?
    public var hint: String?
    public var exitCode: Int32
    public var seconds: Double
    /// Everything the script printed that wasn't an event.
    public var log: [String]

    public init(succeeded: Bool, message: String, code: Code? = nil, detail: String? = nil, fixableBy: String? = nil,
                hint: String? = nil, exitCode: Int32 = 0, seconds: Double = 0, log: [String] = []) {
        self.succeeded = succeeded
        self.message = message
        self.code = code
        self.detail = detail
        self.fixableBy = fixableBy
        self.hint = hint
        self.exitCode = exitCode
        self.seconds = seconds
        self.log = log
    }
}

public enum SkillEvent: Equatable, Sendable {
    case progress(String)
    /// The skill will act after this many seconds. Drives the menu bar countdown.
    case scheduled(seconds: Int, message: String)
}

/// The two commands skills use to report back, so no script hand-builds JSON.
public enum SkillHelpers {
    static let shared = """
    emulate -L zsh
    json() {
      local s=$1
      s=${s//\\\\/\\\\\\\\}
      s=${s//\\"/\\\\\\"}
      s=${s//$'\\n'/\\\\n}
      s=${s//$'\\r'/\\\\r}
      s=${s//$'\\t'/\\\\t}
      s=${s//[[:cntrl:]]/ }
      print -rn -- "\\"$s\\""
    }
    """

    static let result = """
    #!/bin/zsh -f
    # quickly-result ok "message"
    # quickly-result error [--detail TEXT] [--hint TEXT] [--fixable-by user|skill] <code> "message"
    \(shared)
    [[ -n $QUICKLY_RESULT ]] || { print -u2 "quickly-result: QUICKLY_RESULT isn't set"; exit 64 }
    kind=$1; shift
    detail= hint= fixable=unknown
    while [[ $1 == --* ]]; do
      case $1 in
        --detail) detail=$2; shift 2 ;;
        --hint) hint=$2; shift 2 ;;
        --fixable-by) fixable=$2; shift 2 ;;
        *) print -u2 "quickly-result: unknown option $1"; exit 64 ;;
      esac
    done
    case $kind in
      ok)
        print -r -- "{\\"status\\":\\"ok\\",\\"message\\":$(json "${1:-Done}")}" > $QUICKLY_RESULT ;;
      error)
        code=${1:-failed}; message=${2:-Something went wrong}
        print -r -- "{\\"status\\":\\"error\\",\\"message\\":$(json "$message"),\\"error\\":{\\"code\\":$(json "$code"),\\"detail\\":$(json "$detail"),\\"fixableBy\\":$(json "$fixable"),\\"hint\\":$(json "$hint")}}" > $QUICKLY_RESULT ;;
      *) print -u2 "quickly-result: use ok or error"; exit 64 ;;
    esac
    """

    static let event = """
    #!/bin/zsh -f
    # quickly-event progress "message"
    # quickly-event scheduled --in-minutes N | --in-seconds N "message"
    \(shared)
    kind=$1; shift
    seconds=
    while [[ $1 == --* ]]; do
      case $1 in
        --in-minutes) seconds=$(( $2 * 60 )); shift 2 ;;
        --in-seconds) seconds=$(( $2 )); shift 2 ;;
        *) print -u2 "quickly-event: unknown option $1"; exit 64 ;;
      esac
    done
    case $kind in
      progress) print -r -- "::quickly::{\\"type\\":\\"progress\\",\\"message\\":$(json "$1")}" ;;
      scheduled) print -r -- "::quickly::{\\"type\\":\\"scheduled\\",\\"inSeconds\\":${seconds:-0},\\"message\\":$(json "$1")}" ;;
      *) print -u2 "quickly-event: use progress or scheduled"; exit 64 ;;
    esac
    """

    /// Writes the helpers into a folder that goes on every skill's PATH.
    public static func install(into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in [("quickly-result", result), ("quickly-event", event)] {
            let file = folder.appendingPathComponent(name)
            let data = Data((text + "\n").utf8)
            if (try? Data(contentsOf: file)) != data { try data.write(to: file, options: .atomic) }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
    }
}

/// One skill running as a child process.
public final class SkillRun: @unchecked Sendable {
    public let id: String
    public let skill: Skill
    public let arguments: [String: SkillValue]
    public let started = Date()

    private let process = Process()
    private let queue = DispatchQueue(label: "me.birchtree.Quickly.run")
    private var log: [String] = []
    private var errorLines: [String] = []
    private var partial: [ObjectIdentifier: Data] = [:]
    private var openPipes = 2
    private var exited = false
    private var finished = false
    private var stopReason: SkillOutcome.Code?
    private var watch: DeathWatch?
    private var resultFile: URL
    private let onEvent: @Sendable (SkillEvent) -> Void
    private let completion: @Sendable (SkillOutcome) -> Void

    /// Starts the skill. `arguments` must already have passed
    /// `SkillManifest.validate`; they reach the script only as environment
    /// variables (zsh) or argv (AppleScript), never as script text.
    public init(id: String = UUID().uuidString.lowercased(), skill: Skill, arguments: [String: SkillValue], helpers: URL, scratch: URL,
                extraEnvironment: [String: String] = [:], sandboxed: Bool = false,
                onEvent: @escaping @Sendable (SkillEvent) -> Void,
                completion: @escaping @Sendable (SkillOutcome) -> Void) {
        self.id = id
        self.skill = skill
        self.arguments = arguments
        self.onEvent = onEvent
        self.completion = completion
        resultFile = scratch.appendingPathComponent("result-\(id).json")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)

        let manifest = skill.manifest
        // A small, fixed environment: nothing from Matt's shell setup can
        // change what a skill does, and nothing of Claude's leaks into it.
        let home = NSHomeDirectory()
        var environment = [
            "PATH": "\(helpers.path):/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "SHELL": "/bin/zsh",
            "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory(),
        ]
        environment.merge(manifest.environment(for: arguments)) { _, new in new }
        // A panel's page passes these to its own script. Only QUICKLY_ names are let through.
        for (name, value) in extraEnvironment where name.hasPrefix("QUICKLY_") { environment[name] = value }
        environment["QUICKLY_RESULT"] = resultFile.path
        environment["QUICKLY_RUN_ID"] = id
        environment["QUICKLY_SKILL_DIR"] = skill.folder.path
        // A trial run: no network, and nowhere to write but its own scratch folder.
        let sandbox = scratch.appendingPathComponent("sandbox-\(id)", isDirectory: true)
        if sandboxed {
            try? FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
            resultFile = sandbox.appendingPathComponent("result.json")
            environment["QUICKLY_RESULT"] = resultFile.path
            environment["TMPDIR"] = sandbox.path + "/"
        }
        process.environment = environment
        process.currentDirectoryURL = skill.folder
        switch manifest.runner {
        case .zsh where sandboxed:
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = ["-p", ProofSandbox.profile(writable: sandbox), "/bin/zsh", "-f", skill.entryURL.path]
        case _ where sandboxed:
            process.executableURL = URL(fileURLWithPath: "/usr/bin/false")
        case .zsh:
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", skill.entryURL.path]
        case .applescript:
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = [skill.entryURL.path] + manifest.argumentList(for: arguments)
        case .panel:
            // A page isn't a process. The app opens it. Asked to run one, this fails at once.
            process.executableURL = URL(fileURLWithPath: "/usr/bin/false")
        }
        process.standardInput = FileHandle.nullDevice

        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        for (pipe, isError) in [(output, false), (errors, true)] {
            let key = ObjectIdentifier(pipe)
            // The run holds itself until the process ends, so a caller that
            // doesn't keep it still gets the completion.
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                self.queue.async {
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        self.take(Data(), key: key, isError: isError, flush: true)
                        self.openPipes -= 1
                        self.finishIfReady()
                    } else {
                        self.take(data, key: key, isError: isError, flush: false)
                    }
                }
            }
        }
        process.terminationHandler = { _ in
            self.queue.async {
                self.exited = true
                self.watch?.standDown()
                self.watch = nil
                self.finishIfReady()
                // A grandchild that kept the pipes open mustn't hold the result back.
                self.queue.asyncAfter(deadline: .now() + 1) {
                    output.fileHandleForReading.readabilityHandler = nil
                    errors.fileHandleForReading.readabilityHandler = nil
                    self.openPipes = 0
                    self.finishIfReady()
                }
            }
        }

        do {
            try process.run()
        } catch {
            queue.async {
                self.finished = true
                completion(SkillOutcome(succeeded: false, message: "Couldn't start the skill.", code: .failed,
                                        detail: error.localizedDescription, exitCode: -1))
            }
            return
        }
        // If the app dies, the skill and everything it started die with it.
        let watch = DeathWatch(target: process.processIdentifier, ending: .terminate)
        queue.async {
            if self.exited { watch?.standDown() } else { self.watch = watch }
        }
        let limit = sandboxed ? ProofSandbox.timeoutSeconds : manifest.timeoutSeconds ?? manifest.countdownSeconds(for: arguments).map { $0 + 120 } ?? 60
        queue.asyncAfter(deadline: .now() + .seconds(limit)) { [weak self] in
            self?.stop(because: .timeout)
        }
    }

    public var isRunning: Bool { queue.sync { !finished } }

    /// Ends the skill and everything it started.
    public func cancel() {
        queue.async { self.stop(because: .cancelled) }
    }

    /// Ends the skill before this call returns, for when the app is quitting:
    /// a skill left behind would carry on with nobody able to cancel it.
    public func cancelNow() {
        queue.sync {
            guard !exited else { return }
            stopReason = stopReason ?? .cancelled
            let root = process.processIdentifier
            for pid in Self.descendants(of: root) + [root] { kill(pid, SIGKILL) }
            watch?.standDown()
            watch = nil
        }
    }

    /// The skill's process, for a record of what's running.
    public var processID: pid_t { process.processIdentifier }

    private func stop(because reason: SkillOutcome.Code) {
        guard !finished, !exited, stopReason == nil else { return }
        stopReason = reason
        let root = process.processIdentifier
        let all = Self.descendants(of: root) + [root]
        for pid in all { kill(pid, SIGTERM) }
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.exited else { return }
            for pid in all { kill(pid, SIGKILL) }
        }
    }

    private static func descendants(of pid: pid_t) -> [pid_t] { ProcessTree.descendants(of: pid) }

    private func take(_ data: Data, key: ObjectIdentifier, isError: Bool, flush: Bool) {
        var pending = (partial[key] ?? Data()) + data
        while let newline = pending.firstIndex(of: 0x0A) {
            line(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self), isError: isError)
            pending = pending[pending.index(after: newline)...]
        }
        if flush, !pending.isEmpty {
            line(String(decoding: pending, as: UTF8.self), isError: isError)
            pending = Data()
        }
        partial[key] = Data(pending.prefix(64 * 1024))
    }

    private func line(_ text: String, isError: Bool) {
        if !isError, text.hasPrefix("::quickly::") {
            let json = Data(text.dropFirst("::quickly::".count).utf8)
            if let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let type = object["type"] as? String {
                let message = object["message"] as? String ?? ""
                if type == "scheduled" {
                    onEvent(.scheduled(seconds: (object["inSeconds"] as? NSNumber)?.intValue ?? 0, message: message))
                } else if type == "progress" {
                    onEvent(.progress(message))
                }
                return
            }
        }
        if log.count < 2000 { log.append(text) }
        if isError {
            errorLines.append(text)
            if errorLines.count > 5 { errorLines.removeFirst() }
        }
    }

    private func finishIfReady() {
        guard exited, openPipes <= 0, !finished else { return }
        finished = true
        let status = process.terminationStatus
        var outcome = Self.outcome(exitCode: status, resultFile: resultFile, runner: skill.manifest.runner,
                                   log: log, errorLines: errorLines, stopReason: stopReason)
        outcome.seconds = Date().timeIntervalSince(started)
        try? FileManager.default.removeItem(at: resultFile)
        completion(outcome)
    }

    /// The rules of contract 1 for turning an exit into an outcome.
    static func outcome(exitCode: Int32, resultFile: URL, runner: SkillManifest.Runner, log: [String],
                        errorLines: [String], stopReason: SkillOutcome.Code?) -> SkillOutcome {
        if stopReason == .cancelled {
            return SkillOutcome(succeeded: false, message: "Cancelled.", code: .cancelled, exitCode: 130, log: log)
        }
        if stopReason == .timeout {
            return SkillOutcome(succeeded: false, message: "It took too long, so Quickly stopped it.", code: .timeout,
                                fixableBy: "skill", exitCode: exitCode, log: log)
        }
        var report = (try? Data(contentsOf: resultFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        // An AppleScript returns its result as JSON text on the last line it prints.
        if report == nil, runner == .applescript, let last = log.last(where: { !$0.isEmpty }),
           let object = try? JSONSerialization.jsonObject(with: Data(last.utf8)) as? [String: Any], object["status"] != nil {
            report = object
        }
        let errorText = errorLines.joined(separator: "\n")
        var outcome: SkillOutcome
        if let report {
            let error = report["error"] as? [String: Any]
            func text(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
            let ok = report["status"] as? String == "ok"
            outcome = SkillOutcome(succeeded: ok && exitCode == 0, message: text(report["message"]) ?? (ok ? "Done" : SkillOutcome.genericFailure),
                                   code: ok ? nil : SkillOutcome.Code(rawValue: text(error?["code"]) ?? "") ?? .failed,
                                   detail: text(error?["detail"]), fixableBy: text(error?["fixableBy"]), hint: text(error?["hint"]),
                                   exitCode: exitCode, log: log)
            if ok, exitCode != 0 {
                // The result file wins, but saying ok and exiting with an error isn't a success.
                outcome.code = .failed
                outcome.detail = "The skill reported success, then exited with status \(exitCode)."
            }
        } else if exitCode == 0 {
            outcome = SkillOutcome(succeeded: true, message: "Done", exitCode: 0, log: log)
        } else {
            let code: SkillOutcome.Code = switch exitCode {
            case 2: .badInput
            case 3: .permissionDenied
            case 4: .missingDependency
            case 130: .cancelled
            default: .failed
            }
            outcome = SkillOutcome(succeeded: false, message: SkillOutcome.genericFailure, code: code,
                                   detail: errorText.isEmpty ? "Exit status \(exitCode)." : errorText, exitCode: exitCode, log: log)
        }
        // Errors osascript is known for, said in plain words.
        let haystack = (outcome.detail ?? "") + "\n" + errorText
        if !outcome.succeeded {
            if haystack.contains("-1743") {
                outcome.code = .permissionDenied
                outcome.fixableBy = "user"
                outcome.hint = outcome.hint ?? "Allow Quickly under Privacy & Security > Automation."
            } else if haystack.contains("-1728") || haystack.contains("-1708") {
                outcome.hint = outcome.hint ?? "macOS or the app this skill controls may have changed."
                outcome.fixableBy = outcome.fixableBy ?? "skill"
            }
        }
        return outcome
    }
}

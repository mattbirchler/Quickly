import Foundation

/// Why a call to Claude Code didn't produce an answer. Each case has a
/// message fit to show as is.
public enum ClaudeFailure: Error, Equatable, Sendable {
    /// The `claude` command wasn't in any of these places.
    case notInstalled(checked: [String])
    case notSignedIn(String)
    case usageLimit(String)
    case timedOut
    /// Claude Code ran and reported an error of its own.
    case failed(String)
    /// Claude Code printed something that isn't the JSON it promises.
    case unreadable(String)

    public var title: String {
        switch self {
        case .notInstalled: "Claude Code not found"
        case .notSignedIn: "Claude Code isn't signed in"
        case .usageLimit: "Usage limit reached"
        case .timedOut: "Claude Code took too long"
        case .failed: "Claude Code reported an error"
        case .unreadable: "Couldn't read Claude Code's answer"
        }
    }

    public var message: String {
        switch self {
        case .notInstalled(let checked):
            "Quickly looked for the claude command here:\n" + checked.joined(separator: "\n")
                + "\n\nInstall Claude Code, or set its path in Settings."
        case .notSignedIn(let detail):
            "Open a terminal, run claude, and sign in with /login. Then try again.\n\n" + detail
        case .usageLimit(let detail):
            "Your Claude plan's limit is used up for now. Saved skills still run.\n\n" + detail
        case .timedOut:
            "The call was stopped after waiting too long."
        case .failed(let detail), .unreadable(let detail):
            detail
        }
    }
}

/// Finds the `claude` command. Apps opened from the Finder don't get the
/// shell's PATH, so this checks the usual folders and then asks a login shell.
public enum ClaudeLocator {
    public static var usualPaths: [String] {
        let home = NSHomeDirectory()
        return [
            home + "/.local/bin/claude",
            home + "/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            home + "/.nix-profile/bin/claude",
            "/run/current-system/sw/bin/claude",
        ]
    }

    /// - Parameter override: a path set by hand in Settings. When given, it's
    ///   the only place checked.
    public static func find(override: String? = nil,
                            isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                            askShell: () -> String? = askLoginShell) -> Result<String, ClaudeFailure> {
        if let override, !override.isEmpty {
            let path = (override as NSString).expandingTildeInPath
            return isExecutable(path) ? .success(path) : .failure(.notInstalled(checked: [path]))
        }
        if let found = usualPaths.first(where: isExecutable) { return .success(found) }
        if let fromShell = askShell(), isExecutable(fromShell) { return .success(fromShell) }
        return .failure(.notInstalled(checked: usualPaths + ["the PATH of your login shell"]))
    }

    /// Runs `command -v claude` in a login shell. Takes up to a few seconds
    /// with a heavy shell setup, so it's the last resort.
    public static func askLoginShell() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v claude"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? path : nil
    }
}

/// One headless call: `claude -p` with JSON output.
public struct ClaudeRequest: Sendable {
    public var prompt: String
    /// A JSON Schema. The answer arrives validated against it.
    public var schema: String?
    public var systemPrompt: String?
    public var model: String
    public var timeout: TimeInterval
    /// Extra arguments, for builds that need tools and permissions.
    public var extraArguments: [String]

    public init(prompt: String, schema: String? = nil, systemPrompt: String? = nil, model: String = "haiku",
                timeout: TimeInterval = 60, extraArguments: [String] = []) {
        self.prompt = prompt
        self.schema = schema
        self.systemPrompt = systemPrompt
        self.model = model
        self.timeout = timeout
        self.extraArguments = extraArguments
    }

    /// A quick question that needs no tools: no MCP servers, no skills, no
    /// user settings or hooks, nothing saved. Starts in about two seconds.
    ///
    /// Never `--bare`: that mode ignores the subscription sign-in.
    var arguments: [String] {
        var arguments = ["-p", prompt, "--output-format", "json", "--model", model]
        if let schema { arguments += ["--json-schema", schema] }
        if let systemPrompt { arguments += ["--system-prompt", systemPrompt] }
        if extraArguments.isEmpty {
            arguments += ["--tools", "", "--strict-mcp-config", "--disable-slash-commands",
                          "--setting-sources", "", "--no-session-persistence"]
        } else {
            arguments += extraArguments
        }
        return arguments
    }
}

/// What a successful call returned.
public struct ClaudeReply: Sendable, Equatable {
    public var text: String
    /// The schema-validated answer, as JSON.
    public var structured: Data?
    public var costUSD: Double
    public var sessionID: String?
    public var durationMS: Double

    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        guard let structured else { throw ClaudeFailure.unreadable("The answer had no structured output.") }
        return try JSONDecoder().decode(type, from: structured)
    }

    /// Reads the single JSON object `--output-format json` prints. A failed
    /// sign-in comes back as a result with `is_error: true` and exit status
    /// 0, so the exit status alone says nothing.
    public static func parse(output: Data, errorOutput: String = "") -> Result<ClaudeReply, ClaudeFailure> {
        guard let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any] else {
            let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = text.isEmpty ? errorOutput.trimmingCharacters(in: .whitespacesAndNewlines) : text
            if let failure = classify(detail, status: nil) { return .failure(failure) }
            return .failure(.unreadable(detail.isEmpty ? "Claude Code printed nothing." : String(detail.prefix(600))))
        }
        let text = object["result"] as? String ?? ""
        if object["is_error"] as? Bool == true {
            let status = object["api_error_status"] as? Int
            let detail = text.isEmpty ? (object["subtype"] as? String ?? "Unknown error") : text
            return .failure(classify(detail, status: status) ?? .failed(detail))
        }
        var structured: Data?
        if let value = object["structured_output"], !(value is NSNull) {
            structured = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        }
        return .success(ClaudeReply(text: text, structured: structured,
                                    costUSD: object["total_cost_usd"] as? Double ?? 0,
                                    sessionID: object["session_id"] as? String,
                                    durationMS: object["duration_ms"] as? Double ?? 0))
    }

    private static func classify(_ detail: String, status: Int?) -> ClaudeFailure? {
        let lower = detail.lowercased()
        if status == 401 || lower.contains("/login") || lower.contains("not logged in") || lower.contains("invalid api key")
            || lower.contains("oauth token") || lower.contains("authentication_error") {
            return .notSignedIn(detail)
        }
        if status == 429 || lower.contains("usage limit") || lower.contains("hit your limit") || lower.contains("rate limit")
            || lower.contains("limit reached") || lower.contains("session limit") {
            return .usageLimit(detail)
        }
        return nil
    }
}

/// Anything that can answer a `ClaudeRequest`. Tests use a stand-in that
/// replays recorded output, so they never call the real thing.
public protocol ClaudeRunning: Sendable {
    func run(_ request: ClaudeRequest) async -> Result<ClaudeReply, ClaudeFailure>
}

/// The unmodified `claude` command, signed in by its owner. Quickly only
/// launches it: it never reads, copies or stores a token.
public struct ClaudeCLI: ClaudeRunning {
    public var executable: String
    /// Where calls run. An empty folder, so no project's CLAUDE.md applies.
    public var workingDirectory: URL

    public init(executable: String, workingDirectory: URL) {
        self.executable = executable
        self.workingDirectory = workingDirectory
    }

    public func run(_ request: ClaudeRequest) async -> Result<ClaudeReply, ClaudeFailure> {
        try? FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = request.arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = Self.environment(executable: executable)
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { try process.run() } catch {
                    continuation.resume(returning: .failure(.notInstalled(checked: [executable])))
                    return
                }
                let timedOut = TimeoutFlag()
                let timeout = DispatchWorkItem {
                    guard process.isRunning else { return }
                    timedOut.set()
                    // SIGINT, not SIGTERM, so Claude Code ends its turn cleanly.
                    process.interrupt()
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + request.timeout, execute: timeout)
                // Drain stderr on another thread so a chatty process can't
                // fill the pipe and stall.
                let errorText = ErrorText()
                let group = DispatchGroup()
                DispatchQueue.global().async(group: group) {
                    errorText.set(String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                group.wait()
                timeout.cancel()
                if timedOut.isSet {
                    continuation.resume(returning: .failure(.timedOut))
                } else {
                    continuation.resume(returning: ClaudeReply.parse(output: data, errorOutput: errorText.value))
                }
            }
        }
    }

    /// The app's environment plus a usable PATH, minus anything that would
    /// change who pays: an API key in the environment would bypass the
    /// subscription sign-in.
    static func environment(executable: String) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in environment.keys where key.hasPrefix("CLAUDE") || key.hasPrefix("ANTHROPIC_") {
            environment[key] = nil
        }
        let folder = (executable as NSString).deletingLastPathComponent
        environment["PATH"] = [folder, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
            .joined(separator: ":")
        return environment
    }
}

private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

private final class ErrorText: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func set(_ new: String) { lock.withLock { text = new } }
    var value: String { lock.withLock { text } }
}

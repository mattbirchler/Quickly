import Darwin
import Foundation

/// A query that starts with "!": a command for the shell.
public struct TerminalCommand: Equatable, Sendable {
    /// What follows the "!".
    public let text: String

    /// Nil when the query isn't a command. A bare "!" is an empty one.
    public init?(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("!") else { return nil }
        text = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
    }

    /// True for a command that wants somebody at the keyboard, changes the
    /// shell it runs in, or keeps going until it's stopped. This is a guess
    /// from the names of the programs; both choices are always offered.
    public var needsTerminal: Bool { Self.segments(of: text).contains(where: Self.needsTerminal) }

    /// Full-screen programs, remote shells, things that ask for a password,
    /// and things that only change the shell they run in.
    private static let interactive: Set<String> = [
        "vi", "vim", "nvim", "nano", "pico", "emacs", "hx", "helix", "micro", "less", "more", "most", "man", "info",
        "top", "htop", "btop", "btm", "glances", "watch", "ncdu", "fzf", "lazygit", "lazydocker", "tig", "k9s", "ranger", "yazi", "nnn", "lf",
        "tmux", "screen", "zellij", "ssh", "mosh", "telnet", "sftp", "ftp", "nc", "sudo", "su", "doas", "passwd", "login",
        "claude", "codex", "gemini", "aider", "opencode", "llm", "ollama",
        "cd", "pushd", "popd", "source", ".", "export", "alias", "unset", "exec", "script", "tail", "expect",
    ]
    /// These open a prompt when they aren't given anything to run.
    private static let prompts: Set<String> = [
        "sh", "bash", "zsh", "fish", "python", "python3", "node", "bun", "deno", "irb", "ruby", "swift", "lua", "ghci", "iex", "php", "R", "julia",
        "sqlite3", "psql", "mysql", "redis-cli", "mongosh", "bc",
    ]
    /// Words that come before the program that really runs.
    private static let wrappers: Set<String> = ["env", "command", "nohup", "time", "nice", "caffeinate", "builtin", "noglob"]

    private static func needsTerminal(_ segment: [String]) -> Bool {
        var words = segment[...]
        while let first = words.first, wrappers.contains(first) || first.contains(/^[A-Za-z_][A-Za-z0-9_]*=/) { words.removeFirst() }
        guard let first = words.first else { return false }
        let program = (first as NSString).lastPathComponent
        let arguments = Array(words.dropFirst())
        func has(_ options: String...) -> Bool { arguments.contains { options.contains($0) } }
        // The way a flag is written when it's bundled with others: "-am".
        func flag(_ letter: Character) -> Bool {
            arguments.contains { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains(letter) }
        }
        let verb = arguments.first { !$0.hasPrefix("-") }
        if has("--help", "--version") { return false }
        if has("--watch", "--interactive") { return true }
        switch program {
        case "claude", "gemini": return !has("-p", "--print", "--prompt")
        case "tail": return flag("f") || flag("F")
        case "ping": return !flag("c")
        case "log": return verb == "stream"
        case "git":
            switch verb {
            case "commit": return !flag("m") && !flag("F") && !has("--no-edit", "--message", "--file") && !arguments.contains { $0.hasPrefix("--message=") }
            case "rebase": return flag("i")
            case "add", "checkout", "restore", "reset", "stash": return flag("p") || flag("i") || has("--patch")
            default: return false
            }
        case "npm", "pnpm", "yarn", "bun":
            if arguments.isEmpty { return prompts.contains(program) }
            return !Set(arguments).isDisjoint(with: ["dev", "start", "serve", "watch", "init", "create", "login", "preview"])
        case "npx", "bunx": return true
        case "brew": return ["install", "upgrade", "reinstall", "uninstall"].contains(verb)
        case "docker", "podman", "kubectl":
            return has("-it", "-ti", "--tty") || (verb == "logs" && flag("f")) || verb == "attach"
        case "gh": return verb == "auth" || (has("create") && arguments.count < 3)
        default:
            if prompts.contains(program) { return arguments.isEmpty || flag("i") }
            return interactive.contains(program)
        }
    }

    /// The commands in a line, split at pipes, ";" and "&&", as words with
    /// their quotes taken off.
    static func segments(of line: String) -> [[String]] {
        var segments: [[String]] = [[]]
        var word = "", started = false, quote: Character?, escaped = false
        func endWord() {
            if started { segments[segments.count - 1].append(word) }
            word = ""
            started = false
        }
        for character in line {
            if escaped {
                word.append(character)
                started = true
                escaped = false
            } else if let open = quote {
                if character == open { quote = nil } else if character == "\\", open == "\"" { escaped = true } else { word.append(character) }
            } else {
                switch character {
                case "\\": escaped = true
                case "'", "\"": quote = character; started = true
                case "|", ";", "&", "\n", "(", ")": endWord(); segments.append([])
                case " ", "\t": endWord()
                default: word.append(character); started = true
                }
            }
        }
        endWord()
        return segments.filter { !$0.isEmpty }
    }
}

/// One command, run in the user's own shell with no terminal attached.
public final class CommandRun: @unchecked Sendable {
    public struct Outcome: Equatable, Sendable {
        public let status: Int32
        /// What it printed, both streams together, without color codes.
        public let output: String
        public let wasStopped: Bool
        public var succeeded: Bool { status == 0 }

        public init(status: Int32, output: String, wasStopped: Bool = false) {
            self.status = status
            self.output = output
            self.wasStopped = wasStopped
        }

        /// The program gave up because nobody could answer it.
        public var wantedTerminal: Bool {
            guard !succeeded else { return false }
            let text = output.lowercased()
            return ["not a tty", "not a terminal", "a terminal is required", "terminal required", "no tty present", "inappropriate ioctl",
                    "/dev/tty", "device not configured", "term environment variable not set", "could not read username"].contains { text.contains($0) }
        }
    }

    /// The most that's read back. The end of a long output says the most.
    static let outputLimit: UInt64 = 200_000

    private let process = Process()
    private let output = FileManager.default.temporaryDirectory.appendingPathComponent("quickly-" + UUID().uuidString)
    private let lock = NSLock()
    private var stopped = false

    /// The shell from the user's account, the one a terminal would start.
    public static var userShell: String {
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return "/bin/zsh" }
        let path = String(cString: shell)
        return FileManager.default.isExecutableFile(atPath: path) ? path : "/bin/zsh"
    }

    /// - Parameter interactive: loads the user's aliases and functions as a
    ///   terminal would. Tests leave it off, since such a shell takes over
    ///   the terminal the tests run in.
    public init(_ command: String, shell: String = userShell, interactive: Bool = true, folder: String = NSHomeDirectory()) {
        process.executableURL = URL(fileURLWithPath: shell)
        // The output goes to a file from inside the shell. That leaves out
        // whatever the startup files print, and a server left running with
        // "&" can't hold a pipe open and make this wait for it.
        // The command is an argument, never script text, and `eval` reads it
        // once the output is in place, so its mistakes are reported too.
        let script = shell.hasSuffix("/fish")
            ? "begin; eval $argv[2]; end >$QUICKLY_OUTPUT 2>&1"
            : "exec >|\"$QUICKLY_OUTPUT\" 2>&1\nunset QUICKLY_OUTPUT\neval \"$1\""
        process.arguments = (interactive ? ["-l", "-i"] : []) + ["-c", script, "quickly", command]
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        var environment = ProcessInfo.processInfo.environment
        environment["QUICKLY_OUTPUT"] = output.path
        environment["TERM"] = "dumb"
        environment["PAGER"] = "cat"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
    }

    public func start(onEnd: @escaping @Sendable (Outcome) -> Void) throws {
        process.terminationHandler = { [self] process in
            let text = readOutput()
            try? FileManager.default.removeItem(at: output)
            onEnd(Outcome(status: process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus,
                          output: text, wasStopped: lock.withLock { stopped }))
        }
        try process.run()
    }

    /// Asks everything the command started to end, and makes it two seconds
    /// later. An interactive shell ignores the asking.
    public func stop(now: Bool = false) {
        guard process.isRunning else { return }
        lock.withLock { stopped = true }
        let pid = process.processIdentifier
        guard let began = ProcessTree.startTime(of: pid) else { return }
        if now {
            ProcessTree.end(pid, startedAt: began)
            return
        }
        for target in ProcessTree.descendants(of: pid) + [pid] { kill(target, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { ProcessTree.end(pid, startedAt: began) }
    }

    private func readOutput() -> String {
        guard let file = try? FileHandle(forReadingFrom: output) else { return "" }
        defer { try? file.close() }
        let length = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: length > Self.outputLimit ? length - Self.outputLimit : 0)
        return Self.plain(String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self))
    }

    static func plain(_ text: String) -> String {
        text.replacing(/\u{1B}\[[0-9;?]*[ -\/]*[@-~]|\u{1B}\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\)/, with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            // A progress line rewrites itself after each carriage return.
            .map { $0.split(separator: "\r").last.map(String.init) ?? "" }
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
    }
}

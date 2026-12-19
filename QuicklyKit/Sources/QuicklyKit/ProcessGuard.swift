import Darwin
import Foundation

/// A process and everything it started.
public enum ProcessTree {
    /// Every process `pid` started, deepest first: a skill's `sleep`, its `osascript`.
    public static func descendants(of pid: pid_t) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 256)
        let count = Int(proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size)))
        let children = Array(buffer.prefix(max(0, min(count, buffer.count)))).filter { $0 > 0 }
        return children.flatMap { descendants(of: $0) } + children
    }

    /// When the process started, in microseconds since 1970, or nil when
    /// there is no such process. A process number gets reused; a number
    /// and a start time together name one process.
    public static func startTime(of pid: pid_t) -> Int? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int(info.pbi_start_tvsec) * 1_000_000 + Int(info.pbi_start_tvusec)
    }

    /// Ends the process and all it started, but only if it's the same
    /// process that was recorded. True when something was ended.
    @discardableResult
    public static func end(_ pid: pid_t, startedAt: Int) -> Bool {
        guard startTime(of: pid) == startedAt else { return false }
        for target in descendants(of: pid) + [pid] { kill(target, SIGKILL) }
        return true
    }
}

/// Ends a skill or a build if this app dies first.
///
/// A crash or a force quit skips every bit of cleanup code, and macOS
/// doesn't end a dead app's children. A shutdown countdown would carry on
/// with nothing on screen to cancel it. So each run gets a tiny shell that
/// waits on a pipe only this app holds open. The pipe closes when the app
/// is gone, however it went, and the shell ends the run.
public final class DeathWatch: @unchecked Sendable {
    public enum Ending: String, Sendable {
        /// SIGTERM to the whole tree, then SIGKILL: for skills.
        case terminate
        /// SIGINT first, so Claude Code ends its turn cleanly, then SIGKILL.
        case interrupt
    }

    private let process = Process()
    private let pipe = Pipe()

    // The process number arrives as an argument, never as script text.
    private static let script = """
    read -r _
    list() { for c in $(/usr/bin/pgrep -P "$1"); do list "$c"; done; echo "$1"; }
    all=$(list "$1")
    if [ "$2" = interrupt ]; then
      kill -INT "$1" 2>/dev/null
      n=0; while kill -0 "$1" 2>/dev/null && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n+1)); done
    else
      kill -TERM $all 2>/dev/null
      n=0; while kill -0 "$1" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 0.1; n=$((n+1)); done
    fi
    kill -KILL $all 2>/dev/null
    exit 0
    """

    /// Starts watching. Nil when the watcher couldn't start; the run goes on without one.
    public init?(target: pid_t, ending: Ending) {
        guard target > 0 else { return nil }
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", Self.script, "quickly-watch", String(target), ending.rawValue]
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        try? pipe.fileHandleForReading.close()
    }

    /// The run ended by itself: the watcher goes away without touching anything.
    public func standDown() {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        try? pipe.fileHandleForWriting.close()
    }

    /// Lets go of the pipe the way a dying app would. For tests.
    func abandon() {
        try? pipe.fileHandleForWriting.close()
    }
}

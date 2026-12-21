import Foundation
import Testing
@testable import QuicklyKit

struct TerminalCommandTests {
    @Test func onlyALeadingBangMakesACommand() {
        #expect(TerminalCommand(query: "!ls -la")?.text == "ls -la")
        #expect(TerminalCommand(query: "  ! ls ")?.text == "ls")
        #expect(TerminalCommand(query: "!")?.text == "")
        #expect(TerminalCommand(query: "hello!") == nil)
    }

    @Test(arguments: ["ls", "open -a Safari", "git status", "git commit -am 'wip'", "git log | head -3", "python3 x.py", "echo vim",
                      "echo 'a; vim b'", "ping -c 1 host", "tail -n 5 log", "claude -p hi", "npm test", "ssh --version", "make build && say done"])
    func theseJustRun(_ text: String) {
        #expect(TerminalCommand(query: "!" + text)?.needsTerminal == false)
    }

    @Test(arguments: ["vim notes", "sudo ls", "ssh host", "cd ~/Apps", "cd ~/Apps && git status", "git commit", "git rebase -i main", "python3",
                      "FOO=1 htop", "/usr/bin/top", "ping host", "tail -f log", "claude", "npm run dev", "cat x | less", "docker run -it alpine", "git log; vim"])
    func theseGoToTheTerminal(_ text: String) {
        #expect(TerminalCommand(query: "!" + text)?.needsTerminal == true)
    }

    private func run(_ command: String, stopAfter: Double? = nil) async throws -> CommandRun.Outcome {
        let run = CommandRun(command, shell: "/bin/zsh", interactive: false)
        return try await withCheckedThrowingContinuation { continuation in
            do { try run.start { continuation.resume(returning: $0) } } catch { continuation.resume(throwing: error) }
            if let stopAfter { DispatchQueue.global().asyncAfter(deadline: .now() + stopAfter) { run.stop() } }
        }
    }

    @Test func bothStreamsAndTheStatusComeBack() async throws {
        #expect(try await run("echo one; echo two >&2; exit 3") == .init(status: 3, output: "one\ntwo"))
        #expect(try await run("true") == .init(status: 0, output: ""))
        #expect(try await run("echo $PWD").output == NSHomeDirectory())
    }

    @Test func aMistakeInTheCommandIsReported() async throws {
        let outcome = try await run("echo 'unfinished")
        #expect(!outcome.succeeded)
        #expect(outcome.output.contains("unmatched"))
    }

    @Test func somethingLeftRunningDoesNotHoldItUp() async throws {
        let began = Date()
        #expect(try await run("sleep 5 & echo started").output == "started")
        #expect(Date().timeIntervalSince(began) < 3)
    }

    @Test func stoppingEndsWhatItStarted() async throws {
        let began = Date()
        let outcome = try await run("sleep 30; echo late", stopAfter: 0.4)
        #expect(outcome.wasStopped)
        #expect(!outcome.output.contains("late"))
        #expect(Date().timeIntervalSince(began) < 5)
    }

    @Test func aProgramThatNeedsAKeyboardIsRecognized() {
        #expect(CommandRun.Outcome(status: 1, output: "sudo: a terminal is required to read the password").wantedTerminal)
        #expect(!CommandRun.Outcome(status: 0, output: "not a tty").wantedTerminal)
        #expect(!CommandRun.Outcome(status: 1, output: "No such file").wantedTerminal)
    }

    @Test func colorsAndProgressLinesAreCleaned() {
        #expect(CommandRun.plain("\u{1B}[31mred\u{1B}[0m\n10%\r50%\r100%\r\ndone\n") == "red\n100%\ndone")
    }
}

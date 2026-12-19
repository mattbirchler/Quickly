import Foundation
import Testing
@testable import QuicklyKit

/// Output recorded from Claude Code 2.1.353 (trimmed), and failure shapes
/// written to match its documented result format.
private enum Recorded {
    static let success = Data(#"""
    {"type":"result","subtype":"success","is_error":false,"duration_ms":816,"duration_api_ms":789,"num_turns":2,
     "result":"{\"greeting\":\"Hello there!\"}","stop_reason":"tool_use","session_id":"62e0ba87-0265-4f03-9924-477e00e38dc3",
     "total_cost_usd":0.0002538,"api_error_status":null,"structured_output":{"greeting":"Hello there!"},
     "permission_denials":[],"terminal_reason":"completed"}
    """#.utf8)

    static let notSignedIn = Data(#"""
    {"type":"result","subtype":"success","is_error":true,"duration_ms":120,"result":"Invalid API key · Please run /login",
     "session_id":"a","total_cost_usd":0,"api_error_status":401}
    """#.utf8)

    static let usageLimit = Data(#"""
    {"type":"result","subtype":"success","is_error":true,"duration_ms":300,"result":"You've hit your limit · resets 3pm",
     "session_id":"a","total_cost_usd":0,"api_error_status":429}
    """#.utf8)

    static let otherError = Data(#"""
    {"type":"result","subtype":"error_max_turns","is_error":true,"duration_ms":300,"result":"","session_id":"a","total_cost_usd":0.01}
    """#.utf8)
}

private struct Greeting: Decodable, Equatable {
    let greeting: String
}

@Suite struct ClaudeReplyTests {
    @Test func readsAStructuredAnswer() throws {
        let reply = try ClaudeReply.parse(output: Recorded.success).get()
        #expect(try reply.decode(Greeting.self) == Greeting(greeting: "Hello there!"))
        #expect(reply.costUSD == 0.0002538)
        #expect(reply.sessionID == "62e0ba87-0265-4f03-9924-477e00e38dc3")
    }

    @Test func aFailedSignInIsAnErrorEvenWithExitStatusZero() {
        guard case .failure(.notSignedIn) = ClaudeReply.parse(output: Recorded.notSignedIn) else {
            Issue.record("expected notSignedIn")
            return
        }
    }

    @Test func recognizesTheUsageLimit() {
        guard case .failure(.usageLimit(let detail)) = ClaudeReply.parse(output: Recorded.usageLimit) else {
            Issue.record("expected usageLimit")
            return
        }
        #expect(detail.contains("resets 3pm"))
    }

    @Test func otherErrorsKeepTheirReason() {
        #expect(ClaudeReply.parse(output: Recorded.otherError) == .failure(.failed("error_max_turns")))
    }

    @Test func outputThatIsNotJSONIsReported() {
        #expect(ClaudeReply.parse(output: Data("zsh: bad interpreter".utf8)) == .failure(.unreadable("zsh: bad interpreter")))
        #expect(ClaudeReply.parse(output: Data(), errorOutput: "Not logged in · Please run /login\n")
                == .failure(.notSignedIn("Not logged in · Please run /login")))
        #expect(ClaudeReply.parse(output: Data()) == .failure(.unreadable("Claude Code printed nothing.")))
    }

    @Test func aTextAnswerWithoutASchemaHasNoStructuredOutput() throws {
        let plain = Data(#"{"type":"result","is_error":false,"result":"Hi","total_cost_usd":0.001}"#.utf8)
        let reply = try ClaudeReply.parse(output: plain).get()
        #expect(reply.text == "Hi")
        #expect(reply.structured == nil)
        #expect(throws: ClaudeFailure.self) { try reply.decode(Greeting.self) }
    }
}

@Suite struct ClaudeLocatorTests {
    @Test func usesTheFirstUsualPathThatExists() {
        let wanted = "/opt/homebrew/bin/claude"
        #expect(ClaudeLocator.find(isExecutable: { $0 == wanted }, askShell: { nil }) == .success(wanted))
    }

    @Test func fallsBackToTheLoginShell() {
        let odd = "/Users/someone/tools/claude"
        #expect(ClaudeLocator.find(isExecutable: { $0 == odd }, askShell: { odd }) == .success(odd))
    }

    @Test func anOverrideIsTheOnlyPlaceChecked() {
        let result = ClaudeLocator.find(override: "/nope/claude", isExecutable: { $0 == "/opt/homebrew/bin/claude" }, askShell: { nil })
        #expect(result == .failure(.notInstalled(checked: ["/nope/claude"])))
    }

    @Test func saysWhereItLooked() {
        guard case .failure(.notInstalled(let checked)) = ClaudeLocator.find(isExecutable: { _ in false }, askShell: { nil }) else {
            Issue.record("expected notInstalled")
            return
        }
        #expect(checked.contains("/opt/homebrew/bin/claude"))
        #expect(checked.last == "the PATH of your login shell")
    }
}

@Suite struct ClaudeRequestTests {
    @Test func aQuickCallLoadsNothingExtraAndNeverUsesBare() {
        let arguments = ClaudeRequest(prompt: "hi", schema: "{}").arguments
        #expect(arguments.starts(with: ["-p", "hi", "--output-format", "json", "--model", "haiku", "--json-schema", "{}"]))
        #expect(arguments.contains("--strict-mcp-config"))
        #expect(!arguments.contains("--bare"))
    }

    @Test func theEnvironmentCarriesNoKeys() {
        let environment = ClaudeCLI.environment(executable: "/opt/homebrew/bin/claude")
        #expect(environment.keys.allSatisfy { !$0.hasPrefix("ANTHROPIC_") && !$0.hasPrefix("CLAUDE") })
        #expect(environment["PATH"]?.hasPrefix("/opt/homebrew/bin:") == true)
    }
}

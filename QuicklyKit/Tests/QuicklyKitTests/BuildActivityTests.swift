import Foundation
import Testing
@testable import QuicklyKit

@Suite struct BuildActivityTests {
    @Test func replayIncludesOnlyPublicMessagesAndSafeToolSummaries() throws {
        let sample = #"""
        {"type":"system","subtype":"init","session_id":"session","written_at":"2026-12-20T12:00:00Z"}
        {"type":"assistant","timestamp":"2026-12-20T12:00:04.111Z","message":{"content":[{"type":"thinking","thinking":"omit"},{"type":"text","text":"Looking at the docs."},{"type":"tool_use","name":"Read","input":{"file_path":"/private/path/connection-reference.md"}}]}}
        {"type":"user","message":{"content":[{"type":"tool_result","content":"omit"}]}}
        {"type":"system","subtype":"permission_denied","tool_name":"Bash","message":"omit"}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"WebFetch","input":{"url":"https://example.org/path?secret=omit"}}]}}
        {"incomplete":
        """#
        let steps = BuildStep.replay(Data(sample.utf8), created: .distantPast)
        #expect(steps.map(\.text) == ["Claude Code started", "Looking at the docs.", "Reading connection-reference.md", "Permission denied for Bash", "Reading example.org"])
        #expect(steps.map(\.kind) == [.phase, .message, .tool, .warning, .tool])
        #expect(Int(steps[1].time.timeIntervalSince(steps[0].time)) == 4)
        #expect(try JSONDecoder().decode([BuildStep].self, from: JSONEncoder().encode(steps)) == steps)
    }

    @Test func historyIsBoundedAndKeepsTheLatestEvents() {
        let line = #"{"type":"assistant","message":{"content":[{"type":"text","text":"hello"}]}}"#
        let sample = String(repeating: line + "\n", count: 200) + line.replacingOccurrences(of: "hello", with: "done")
        let steps = BuildStep.replay(Data(sample.utf8), created: Date())
        #expect(steps.count == 150)
        #expect(steps.last?.text == "done")
    }
}

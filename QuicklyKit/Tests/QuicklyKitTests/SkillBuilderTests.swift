import Foundation
import Testing
@testable import QuicklyKit

@Suite struct SkillBuilderTests {
    @Test func theSessionIsLockedDown() {
        let arguments = SkillBuilder.arguments(prompt: "x", model: "sonnet")
        func value(after flag: String) -> String { arguments[arguments.firstIndex(of: flag)! + 1] }
        #expect(value(after: "--permission-mode") == "dontAsk")
        #expect(value(after: "--permission-prompts") == "none")
        #expect(value(after: "--setting-sources") == "")
        #expect(arguments.contains("--strict-mcp-config"))
        #expect(!arguments.contains("--bare"))
        let allowed = arguments[(arguments.firstIndex(of: "--allowedTools")! + 1)..<arguments.firstIndex(of: "--disallowedTools")!]
        // Nothing allowed can run a script, reach outside the job folder to write, or read the home folder.
        #expect(!allowed.contains("Bash"))
        #expect(!allowed.contains("Read"))
        #expect(!allowed.contains("Write"))
        #expect(!allowed.contains { $0.contains("osascript") || $0.contains("zsh -n *") || $0.contains("man") })
        let denied = arguments[(arguments.firstIndex(of: "--disallowedTools")! + 1)...]
        for command in ["osascript", "sudo", "shutdown", "pmset", "open", "kill", "curl"] {
            #expect(denied.contains("Bash(\(command) *)"))
        }
        #expect(SkillBuilder.arguments(prompt: "x", model: "sonnet", resume: "abc").suffix(2) == ["--resume", "abc"])
    }

    @Test func readsTheStream() {
        var stream = BuildStream()
        #expect(stream.consume(#"{"type":"system","subtype":"init","session_id":"s1","tools":[]}"#) == [.started(sessionID: "s1")])
        #expect(stream.consume(#"{"type":"assistant","session_id":"s1","message":{"content":[{"type":"tool_use","name":"WebFetch","input":{"url":"https://ss64.com/mac/shutdown.html"}}]}}"#)
            == [.progress("Reading ss64.com")])
        #expect(stream.consume(#"{"type":"system","subtype":"permission_denied","tool_name":"Bash","message":"Permission to use Bash with command osascript has been denied."}"#).count == 1)
        #expect(stream.consume("not json").isEmpty)
        _ = stream.consume(#"{"type":"result","subtype":"success","is_error":false,"result":"","structured_output":{"status":"built","arguments":[{"name":"minutes","value":"10"}],"notes":"n"},"session_id":"s1","total_cost_usd":0.2,"permission_denials":[{"tool_name":"Bash","tool_use_id":"t","tool_input":{"command":"osascript -e 1"}}]}"#)
        #expect(stream.denials == [BuildDenial(tool: "Bash", what: "osascript -e 1")])
        let reply = try! ClaudeReply.parse(output: stream.resultLine!).get()
        #expect(try! reply.decode(BuildReport.self).arguments.first?.value == "10")
    }

    @Test func checksWhatTheBuildLeft() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quickly-job-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let report = BuildReport(status: "built", arguments: [.init(name: "minutes", value: "10"), .init(name: "bogus", value: "1")], notes: "n")
        guard case .failure(let missing) = SkillBuilder.draft(in: folder, report: report) else { Issue.record("no files"); return }
        #expect(missing.canRetry)
        let manifest = #"{"schemaVersion":1,"contract":1,"id":"wait","version":1,"title":"Wait","description":"d","runner":"zsh","entry":"run.zsh","parameters":[{"name":"minutes","type":"integer","default":5,"min":0,"max":60},{"name":"action","type":"enum","values":["a","b"],"default":"a"}],"summaryTemplate":"{action} in {minutes}","examples":["wait"],"risk":"low","permissions":[],"needsAdmin":false}"#
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("skill.json"))
        try Data("if then\n".utf8).write(to: folder.appendingPathComponent("run.zsh"))
        guard case .failure(let syntax) = SkillBuilder.draft(in: folder, report: report) else { Issue.record("bad syntax passed"); return }
        #expect(syntax.message.contains("syntax"))
        try Data("#!/bin/zsh -f\nsudo shutdown -h +$ARG_MINUTES\n".utf8).write(to: folder.appendingPathComponent("run.zsh"))
        let draft = try SkillBuilder.draft(in: folder, report: report).get()
        #expect(draft.arguments == ["minutes": .integer(10), "action": .string("a")])
        #expect(draft.risk.level == .high)
        guard case .failure(let failed) = SkillBuilder.draft(in: folder, report: BuildReport(status: "failed", arguments: [], notes: "Can't.")) else { return }
        #expect(failed == .init(message: "Can't.", canRetry: false))
    }

    /// A real build with Claude Code. Costs money and takes minutes, so it
    /// only runs when asked: QUICKLY_LIVE=1 swift test --filter liveBuild
    @Test(.enabled(if: ProcessInfo.processInfo.environment["QUICKLY_LIVE"] == "1"))
    func liveBuild() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["QUICKLY_JOB"] ?? NSTemporaryDirectory() + "quickly-live-job")
        try? FileManager.default.removeItem(at: folder)
        let claude = try ClaudeLocator.find().get()
        let prompt = SkillBuilder.prompt(for: "turn off my computer in 10 minutes", macOS: ProcessInfo.processInfo.operatingSystemVersionString)
        let result = await withCheckedContinuation { continuation in
            _ = BuildRun(executable: claude, jobFolder: folder, arguments: SkillBuilder.arguments(prompt: prompt, model: "sonnet"),
                         onEvent: { print("EVENT", $0) }, completion: { continuation.resume(returning: $0) })
        }
        print("DENIALS", result.denials)
        let reply = try result.reply.get()
        print("COST", reply.costUSD, "SESSION", result.sessionID ?? "")
        let report = try reply.decode(BuildReport.self)
        print("REPORT", report)
        let draft = try SkillBuilder.draft(in: folder, report: report).get()
        print("SUMMARY", draft.skill.manifest.summary(for: draft.arguments), "RISK", draft.risk)
    }
}

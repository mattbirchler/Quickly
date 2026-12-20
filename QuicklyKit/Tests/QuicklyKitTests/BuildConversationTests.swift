import Foundation
import Testing
@testable import QuicklyKit

@Suite struct BuildConversationTests {
    @Test func aQuestionComesBackInTheReport() throws {
        let json = #"{"status":"needs_input","arguments":[],"notes":"Two apps fit.","question":{"text":"Which music app?","options":["Music","Spotify","Music"," "]}}"#
        let report = try JSONDecoder().decode(BuildReport.self, from: Data(json.utf8))
        #expect(report.status == "needs_input")
        #expect(report.question?.cleaned == BuildQuestion(text: "Which music app?", options: ["Music", "Spotify"]))
        let built = try JSONDecoder().decode(BuildReport.self, from: Data(#"{"status":"built","arguments":[],"notes":""}"#.utf8))
        #expect(built.question == nil)
        #expect(BuildQuestion(text: " ", options: ["a"]).cleaned == nil)
    }

    @Test func theSchemaIsValidJSONAndAllowsAQuestion() throws {
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(SkillBuilder.schema.utf8)) as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(properties["question"] != nil)
        #expect((schema["required"] as? [String]) == ["status", "arguments", "notes"])
        _ = try JSONSerialization.jsonObject(with: Data(BuildSketch.schema.utf8))
    }

    @Test func onlyPlainLooksCanBeAllowedOnce() {
        func rule(_ tool: String, _ what: String) -> String? { BuildDenial(tool: tool, what: what).allowOnceRule }
        #expect(rule("Read", "/Users/matt/Music/Library.xml") == "Read(//Users/matt/Music/Library.xml)")
        #expect(rule("Bash", "mdls -name kMDItemVersion /Applications/Notes.app") == "Bash(mdls -name kMDItemVersion /Applications/Notes.app)")
        #expect(rule("Bash", "defaults read com.apple.dock") != nil)
        #expect(rule("Bash", "pmset -g batt") != nil)
        // Running, writing, chaining and the network stay refused.
        #expect(rule("Bash", "defaults write com.apple.dock autohide -bool true") == nil)
        #expect(rule("Bash", "pmset sleepnow") == nil)
        #expect(rule("Bash", "cat /etc/hosts; rm -rf ~") == nil)
        #expect(rule("Bash", "cat $(which zsh)") == nil)
        #expect(rule("Bash", "ls > out.txt") == nil)
        #expect(rule("Bash", "osascript -e beep") == nil)
        #expect(rule("Bash", "curl https://example.com") == nil)
        #expect(rule("Bash", "zsh run.zsh") == nil)
        #expect(rule("Write", "/Users/matt/Desktop/x.txt") == nil)
        #expect(rule("Edit", "/etc/hosts") == nil)
        // Private places stay closed whoever asks.
        #expect(rule("Read", "/Users/matt/.ssh/id_ed25519") == nil)
        #expect(rule("Bash", "cat /Users/matt/.aws/credentials") == nil)
        #expect(rule("Read", "/Users/matt/Documents/../.ssh/config") == nil)
    }

    @Test func anAllowedRuleIsAddedToTheCommandLine() {
        let arguments = SkillBuilder.arguments(prompt: "p", model: "sonnet", resume: "abc", allowingOnce: ["Bash(mdls x)"])
        let allowed = arguments[(arguments.firstIndex(of: "--allowedTools")! + 1)..<arguments.firstIndex(of: "--disallowedTools")!]
        #expect(allowed.contains("Bash(mdls x)"))
        #expect(!SkillBuilder.arguments(prompt: "p", model: "sonnet").contains("Bash(mdls x)"))
    }

    @Test func aFinishedWriteIsReported() {
        var stream = BuildStream()
        let use = #"{"type":"assistant","session_id":"s","message":{"content":[{"type":"tool_use","id":"t1","name":"Write","input":{"file_path":"/job/index.html"}}]}}"#
        #expect(stream.consume(use) == [.started(sessionID: "s"), .progress("Writing index.html")])
        let done = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"#
        #expect(stream.consume(done) == [.wrote("index.html")])
        #expect(stream.consume(done) == [])
        let failed = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"Edit","input":{"file_path":"/job/index.html"}}]}}"#
        _ = stream.consume(failed)
        #expect(stream.consume(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","is_error":true,"content":"no"}]}}"#) == [])
    }

    @Test func theSketchReadsAsOneLine() {
        let sketch = BuildSketch(title: "Tea timer", summary: "Counts down your tea.", inputs: ["minutes", "color"], shape: "panel", risk: "low")
        #expect(sketch.line == "Inputs: minutes, color  ·  Opens a panel  ·  Low risk")
        #expect(BuildSketch(title: "t", summary: "s", inputs: [], shape: "script", risk: "high").line == "Runs a script  ·  High risk")
    }
}

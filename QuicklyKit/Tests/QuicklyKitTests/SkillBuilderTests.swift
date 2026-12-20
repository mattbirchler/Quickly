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

@Suite struct SkillRouterTests {
    private let power = SkillManifest(
        id: "power-after-delay", title: "Power action after a delay", description: "Shut down, restart or sleep this Mac after a number of minutes.",
        parameters: [
            SkillParameter(name: "action", type: .choice, default: .string("shutdown"), values: ["shutdown", "restart", "sleep"]),
            SkillParameter(name: "minutes", type: .integer, default: .integer(10), min: 0, max: 1440),
        ],
        summaryTemplate: "{action} in {minutes}", examples: ["turn off my computer in 10 minutes"])

    private func resolve(_ request: String, _ kind: RouterDecision.Kind, _ arguments: [String: String] = [:], confidence: Double = 0.95,
                         skill: String = "power-after-delay") -> Routed {
        SkillRouter.resolve(RouterDecision(decision: kind, skillID: skill, arguments: arguments, confidence: confidence),
                            request: request, candidates: [power])
    }

    @Test func reusesWithTypedArguments() {
        #expect(resolve("shut down in forty minutes", .reuse, ["action": "shutdown", "minutes": "forty minutes"])
            == .reuse(skillID: "power-after-delay", arguments: ["action": .string("shutdown"), "minutes": .integer(40)], missing: [], confidence: 0.95))
        #expect(resolve("restart in an hour and a half", .reuse, ["action": "restart", "minutes": "an hour and a half"])
            == .reuse(skillID: "power-after-delay", arguments: ["action": .string("restart"), "minutes": .integer(90)], missing: [], confidence: 0.95))
    }

    @Test func aValueTheRequestDoesNotGiveIsMissing() {
        #expect(resolve("shut down later", .reuse, ["action": "shutdown"])
            == .reuse(skillID: "power-after-delay", arguments: ["action": .string("shutdown")], missing: ["minutes"], confidence: 0.95))
    }

    @Test func aMadeUpNumberNeverReachesTheCard() {
        // The model did the arithmetic: the request's own words are used instead.
        #expect(resolve("power down in half an hour", .reuse, ["action": "shutdown", "minutes": "30"])
            == .reuse(skillID: "power-after-delay", arguments: ["action": .string("shutdown"), "minutes": .integer(30)], missing: [], confidence: 0.95))
        // The model invented a number for a clock time: the skill can't do this as it is.
        #expect(resolve("restart tomorrow morning at 7", .reuse, ["action": "restart", "minutes": "40"]) == .extend(skillID: "power-after-delay"))
        #expect(resolve("shut down at 11 pm", .reuse, ["action": "shutdown", "minutes": "11 pm"]) == .extend(skillID: "power-after-delay"))
    }

    @Test func theRequestWinsOverAWrongChoice() {
        #expect(resolve("restart in 5 minutes", .reuse, ["action": "sleep", "minutes": "5"])
            == .reuse(skillID: "power-after-delay", arguments: ["action": .string("restart"), "minutes": .integer(5)], missing: [], confidence: 0.95))
    }

    @Test func guardsTheDecision() {
        #expect(resolve("shut down in 5 minutes", .reuse, ["minutes": "5"], skill: "no-such-skill") == .build)
        #expect(resolve("shut down in 5 minutes", .reuse, ["minutes": "5"], confidence: 0.5) == .choose(["power-after-delay"]))
        #expect(resolve("how do I shut down a mac", .reuse, [:]) == .answer)
        #expect(resolve("eject all drives", .answer) == .build)
        #expect(resolve("why is the sky blue", .build) == .answer)
        #expect(resolve("can you shut down in 5 minutes", .reuse, ["minutes": "5"])
            == .reuse(skillID: "power-after-delay", arguments: ["minutes": .integer(5)], missing: ["action"], confidence: 0.95))
    }

    @Test func readsAmountsFromARequest() {
        #expect(ArgumentReader.amounts(in: "power down the mac in half an hour") == ["half an hour"])
        #expect(ArgumentReader.amounts(in: "timer 1h30m") == ["1h30m"])
        #expect(ArgumentReader.amounts(in: "timer until 3:30 pm").isEmpty)
        #expect(ArgumentReader.amounts(in: "shut down at 11 pm").isEmpty)
        #expect(NumberWords.value(of: "forty five") == 45)
        #expect(NumberWords.value(of: "a hundred and ten") == 110)
        #expect(NumberWords.value(of: "a") == nil)
    }
}

@Suite struct RouterKnownValueTests {
    private let stats = SkillManifest(
        id: "podcast-stats", title: "Podcast stats", description: "Download numbers for your shows.",
        parameters: [
            SkillParameter(name: "view", type: .choice, default: .string("summary"), values: ["summary", "episode"]),
            SkillParameter(name: "episode", type: .string, default: .string("latest")),
            SkillParameter(name: "days", type: .integer, default: .integer(30), min: 1, max: 3650),
            SkillParameter(name: "show", type: .string, default: .string("")),
        ],
        summaryTemplate: "x", examples: ["how many downloads did I get this week"])

    private var known: SkillManifest {
        var stats = stats
        stats.requests = [SkillAPI(name: "stats", connection: "Birchcast", method: .GET, path: "/shows/{slug}/stats")]
        return KnownValues.apply(["show": [KnownValue(value: "abc", label: "A Better Computer"), KnownValue(value: "comfort-zone", label: "Comfort Zone")]], to: stats)
    }

    private func resolve(_ request: String, _ arguments: [String: String], kind: RouterDecision.Kind = .reuse) -> Routed {
        SkillRouter.resolve(RouterDecision(decision: kind, skillID: "podcast-stats", arguments: arguments, confidence: 0.9),
                            request: request, candidates: [known])
    }

    @Test func thePromptListsKnownValues() {
        #expect(SkillRouter.prompt(request: "x", candidates: [known]).contains(#"show (text, known values: "A Better Computer", "Comfort Zone")"#))
        #expect(SkillRouter.prompt(request: "x", candidates: [stats]).contains("show (text)"))
    }

    @Test func aNamedShowIsFilledInWhenTheModelDropsIt() {
        #expect(resolve("comfort zone downloads last 30 days", ["days": "30"])
            == .reuse(skillID: "podcast-stats", arguments: ["days": .integer(30), "show": .string("comfort-zone")], missing: ["view", "episode"], confidence: 0.9))
    }

    @Test func aShowGivenToTheWrongParameterMoves() {
        #expect(resolve("how many downloads did comfort zone get this month", ["episode": "comfort zone", "days": "30"])
            == .reuse(skillID: "podcast-stats", arguments: ["show": .string("comfort-zone")], missing: ["view", "episode", "days"], confidence: 0.9))
    }

    @Test func aLabelBecomesItsValue() {
        #expect(resolve("birchcast stats for Comfort Zone", ["show": "Comfort Zone", "view": "summary"])
            == .reuse(skillID: "podcast-stats", arguments: ["view": .string("summary"), "show": .string("comfort-zone")], missing: ["episode", "days"], confidence: 0.9))
    }

    @Test func withoutKnownValuesNothingIsGuessed() {
        let routed = SkillRouter.resolve(RouterDecision(decision: .reuse, skillID: "podcast-stats", arguments: ["days": "30"], confidence: 0.9),
                                         request: "comfort zone downloads last 30 days", candidates: [stats])
        #expect(routed == .reuse(skillID: "podcast-stats", arguments: ["days": .integer(30)], missing: ["view", "episode", "show"], confidence: 0.9))
    }

    @Test func panelsReportCleanValues() {
        let raw: [Any] = [["value": "comfort-zone", "label": "  Comfort\nZone "], "abc", ["value": "abc"], ["label": "no value"], 42, ["value": ""]]
        #expect(KnownValues.sanitize(raw, parameter: "show", in: stats)
            == [KnownValue(value: "comfort-zone", label: "Comfort Zone"), KnownValue(value: "abc", label: "abc")])
        #expect(KnownValues.sanitize(raw, parameter: "days", in: stats) == nil)
        #expect(KnownValues.sanitize(raw, parameter: "nope", in: stats) == nil)
    }

    @Test func applyingKnownValuesLeavesOthersAlone() {
        #expect(known.parameters.first { $0.name == "episode" } == stats.parameters.first { $0.name == "episode" })
        #expect(KnownValues.apply([:], to: stats) == stats)
    }

    @Test func findsTheWidgetRequestsCore() {
        #expect(SkillRouter.widgetCore(of: "add a widget for comfort zone downloads from birchcast") == "comfort zone downloads from birchcast")
        #expect(SkillRouter.widgetCore(of: "make a widget showing my open orders") == "my open orders")
        #expect(SkillRouter.widgetCore(of: "widget for wifi state") == "wifi state")
        #expect(SkillRouter.widgetCore(of: "pin comfort zone downloads to home") == "comfort zone downloads")
        #expect(SkillRouter.widgetCore(of: "add a home widget for downloads to my home") == "downloads")
        #expect(SkillRouter.widgetCore(of: "comfort zone downloads") == nil)
        #expect(SkillRouter.widgetCore(of: "build a widget gallery") == nil)
    }

    @Test func namingAKnownValueOverrulesTheWrongKind() {
        // Apple's model found the show but called it a build.
        #expect(resolve("comfort zone downloads last 30 days", [:], kind: .build)
            == .reuse(skillID: "podcast-stats", arguments: ["days": .integer(30), "show": .string("comfort-zone")], missing: ["view", "episode"], confidence: 0.9))
        // A question about a connected skill's show isn't general knowledge.
        #expect(resolve("how many downloads did comfort zone get", ["show": "Comfort Zone"], kind: .answer)
            == .reuse(skillID: "podcast-stats", arguments: ["show": .string("comfort-zone")], missing: ["view", "episode", "days"], confidence: 0.9))
        // Without a named value, the kind stands.
        #expect(resolve("eject my drives", [:], kind: .build) == .build)
    }

    @Test func aPlainSuggestionIsNotAKnownValue() {
        var hinted = stats
        hinted.parameters[1].suggestions = [.string("latest")]
        #expect(SkillRouter.prompt(request: "x", candidates: [hinted]).contains("episode (text)"))
        #expect(!KnownValues.isNamed(in: "how is the latest episode doing", by: hinted))
    }

    @Test func aRequestWithNoNumberDoesNotInventOne() {
        #expect(!ArgumentReader.statesANumber("how many downloads this month"))
        #expect(ArgumentReader.statesANumber("restart tomorrow morning at 7"))
        #expect(ArgumentReader.statesANumber("shut down in forty minutes"))
    }
}

@Suite struct RouterSecondOpinionTests {
    private let power = SkillManifest(id: "power-after-delay", title: "Power action after a delay", description: "Shut down, restart or sleep this Mac after a number of minutes.",
                                      summaryTemplate: "x", examples: ["turn off my computer in 10 minutes", "restart in an hour", "shut down after 45 minutes"])
    private let timer = SkillManifest(id: "tea-timer", title: "Tea timer", description: "A floating countdown with big colored numbers.",
                                      summaryTemplate: "x", examples: ["4 minute tea timer with big green numbers", "tea timer", "steep my tea for 3 minutes"])

    @Test func theWordsCanOverruleAPick() {
        #expect(SkillRouter.betterMatch(than: "power-after-delay", for: "10-minute timer", in: [power, timer]) == "tea-timer")
    }

    @Test func aGoodPickStands() {
        #expect(SkillRouter.betterMatch(than: "tea-timer", for: "10-minute timer", in: [power, timer]) == nil)
        #expect(SkillRouter.betterMatch(than: "power-after-delay", for: "shut down my computer in 40 minutes", in: [power, timer]) == nil)
        #expect(SkillRouter.betterMatch(than: "power-after-delay", for: "restart in 5 minutes", in: [power, timer]) == nil)
        #expect(SkillRouter.betterMatch(than: "power-after-delay", for: "42", in: [power, timer]) == nil)
    }
}

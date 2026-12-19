import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public struct RouterUnavailable: Error, Equatable, Sendable {
    public let reason: String

    public init(_ reason: String) {
        self.reason = reason
    }
}

#if canImport(FoundationModels)
@Generable(description: "How to handle a request typed into a Mac launcher")
struct AppleRouterOutput {
    @Generable
    enum Kind: String {
        case reuse, extend, build, answer
    }

    @Generable
    struct Argument {
        @Guide(description: "The parameter's name, exactly as listed for the skill")
        var name: String
        @Guide(description: "The words from the request that give this parameter's value")
        var text: String
    }

    @Guide(description: "reuse, extend, build or answer")
    var decision: Kind
    @Guide(description: "The id of the chosen skill, or an empty string for build and answer")
    var skillID: String
    @Guide(description: "For reuse: the parameters the request mentions. Empty otherwise.")
    var arguments: [Argument]
    @Guide(description: "How sure you are of the decision, from 0 to 1", .range(0...1))
    var confidence: Double
}

/// Apple's on-device model. Free, private, and works offline.
public struct AppleRouterModel: SkillRouterModel {
    public let name = "Apple on-device model"

    public init() {}

    /// Nil when the model can be used; otherwise why not, in plain words.
    public static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): "This Mac doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): "Apple Intelligence is turned off in System Settings."
        case .unavailable(.modelNotReady): "Apple's model is still downloading or isn't ready yet."
        case .unavailable(let other): "Apple's model isn't available (\(other))."
        }
    }

    public func route(request: String, candidates: [SkillManifest]) async throws -> RouterDecision {
        if let reason = Self.unavailableReason { throw RouterUnavailable(reason) }
        // A new session each time: one request, one answer, nothing carried over.
        let session = LanguageModelSession(instructions: SkillRouter.instructions)
        let response = try await session.respond(to: SkillRouter.prompt(request: request, candidates: candidates),
                                                 generating: AppleRouterOutput.self,
                                                 options: GenerationOptions(sampling: .greedy))
        let output = response.content
        var arguments: [String: String] = [:]
        for argument in output.arguments { arguments[argument.name] = argument.text }
        return RouterDecision(decision: RouterDecision.Kind(rawValue: output.decision.rawValue) ?? .build,
                              skillID: output.skillID, arguments: arguments, confidence: output.confidence)
    }

    /// Loads the model ahead of the first request.
    public static func prewarm() {
        guard unavailableReason == nil else { return }
        LanguageModelSession(instructions: SkillRouter.instructions).prewarm()
    }
}
#endif

/// What the Claude and Ollama routers are asked to return.
private struct RouterWire: Codable {
    struct Argument: Codable {
        var name: String
        var text: String
    }

    var decision: String
    var skillID: String
    var arguments: [Argument]
    var confidence: Double

    static let schema = """
    {"type":"object","properties":{"decision":{"type":"string","enum":["reuse","extend","build","answer"]},\
    "skillID":{"type":"string"},"arguments":{"type":"array","items":{"type":"object","properties":\
    {"name":{"type":"string"},"text":{"type":"string"}},"required":["name","text"]}},"confidence":{"type":"number"}},\
    "required":["decision","skillID","arguments","confidence"]}
    """

    var decided: RouterDecision {
        var named: [String: String] = [:]
        for argument in arguments { named[argument.name] = argument.text }
        return RouterDecision(decision: RouterDecision.Kind(rawValue: decision) ?? .build, skillID: skillID,
                              arguments: named, confidence: confidence)
    }
}

/// Claude through `claude -p` with a fast model: the fallback when the
/// local model is unavailable or unsure.
public struct ClaudeRouterModel: SkillRouterModel {
    public let name: String
    private let claude: any ClaudeRunning
    private let model: String

    public init(claude: any ClaudeRunning, model: String = "haiku") {
        self.claude = claude
        self.model = model
        name = "Claude (\(model))"
    }

    public func route(request: String, candidates: [SkillManifest]) async throws -> RouterDecision {
        let call = ClaudeRequest(prompt: SkillRouter.prompt(request: request, candidates: candidates), schema: RouterWire.schema,
                                 systemPrompt: SkillRouter.instructions, model: model, timeout: 30)
        return try await claude.run(call).get().decode(RouterWire.self).decided
    }
}

/// A model served by Ollama on this Mac.
public struct OllamaRouterModel: SkillRouterModel {
    public let name: String
    private let model: String
    private let endpoint: URL

    public init(model: String, endpoint: URL = URL(string: "http://127.0.0.1:11434/api/chat")!) {
        self.model = model
        self.endpoint = endpoint
        name = "Ollama (\(model))"
    }

    public func route(request: String, candidates: [SkillManifest]) async throws -> RouterDecision {
        var call = URLRequest(url: endpoint, timeoutInterval: 60)
        call.httpMethod = "POST"
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let schema = try JSONSerialization.jsonObject(with: Data(RouterWire.schema.utf8))
        call.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "stream": false, "format": schema, "options": ["temperature": 0],
            "messages": [["role": "system", "content": SkillRouter.instructions],
                         ["role": "user", "content": SkillRouter.prompt(request: request, candidates: candidates)]],
        ] as [String: Any])
        let (data, response) = try await URLSession.shared.data(for: call)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = (object["message"] as? [String: Any])?["content"] as? String else {
            throw RouterUnavailable("Ollama didn't answer. Is it running, and is \(model) installed?")
        }
        return try JSONDecoder().decode(RouterWire.self, from: Data(content.utf8)).decided
    }
}

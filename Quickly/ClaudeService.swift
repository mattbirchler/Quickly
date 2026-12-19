import AppKit
import QuicklyKit

/// The app's one door to Claude Code. Everything that talks to Claude goes
/// through here, so swapping in an API key later touches one file.
final class ClaudeService {
    static let shared = ClaudeService()
    static let pathKey = "claudePath"

    /// A path typed into Settings, used instead of searching.
    var pathOverride: String {
        get { UserDefaults.standard.string(forKey: Self.pathKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: Self.pathKey) }
    }

    struct CheckResult {
        var path: String
        var greeting: String
        var seconds: Double
        var costUSD: Double
    }

    private struct Greeting: Decodable {
        let greeting: String
    }

    /// Where `claude` is, searched off the main thread (the last resort
    /// starts a login shell, which can take seconds).
    func locate() async -> Result<String, ClaudeFailure> {
        let override = pathOverride
        return await Task.detached { ClaudeLocator.find(override: override) }.value
    }

    /// Finds Claude Code and makes one tiny call, to prove it's installed,
    /// signed in, and has usage left.
    func check() async -> Result<CheckResult, ClaudeFailure> {
        let path: String
        switch await locate() {
        case .success(let found): path = found
        case .failure(let failure): return .failure(failure)
        }
        let cli = ClaudeCLI(executable: path, workingDirectory: AppDelegate.supportFolder.appendingPathComponent("claude"))
        let request = ClaudeRequest(
            prompt: "Reply with a greeting of at most five words.",
            schema: #"{"type":"object","properties":{"greeting":{"type":"string"}},"required":["greeting"],"additionalProperties":false}"#,
            systemPrompt: "You answer in JSON.")
        let started = Date()
        switch await cli.run(request) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let reply):
            guard let greeting = try? reply.decode(Greeting.self) else {
                return .failure(.unreadable("The answer didn't match the schema: " + reply.text))
            }
            return .success(CheckResult(path: path, greeting: greeting.greeting,
                                        seconds: Date().timeIntervalSince(started), costUSD: reply.costUSD))
        }
    }

    static func describe(_ result: Result<CheckResult, ClaudeFailure>) -> (title: String, message: String) {
        switch result {
        case .success(let check):
            let path = (check.path as NSString).abbreviatingWithTildeInPath
            return ("Claude Code is ready",
                    String(format: "Claude answered “%@” in %.1f seconds, using your subscription.\n\nFound at %@. This call counted as about $%.4f of usage.",
                           check.greeting, check.seconds, path, check.costUSD))
        case .failure(let failure):
            return (failure.title, failure.message)
        }
    }
}

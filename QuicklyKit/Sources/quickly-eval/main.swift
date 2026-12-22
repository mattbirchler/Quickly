import Foundation
import QuicklyKit

// quickly-eval: runs the evaluation set against a router model and prints
// how often it picks the right skill and arguments.
//
//   swift run quickly-eval apple
//   swift run quickly-eval claude [model]
//   swift run quickly-eval ollama <model>
//   swift run quickly-eval edit      edits sample text with Apple's model, to read through
//   options: --limit N   --verbose   --kind <plain|paraphrase|numbers|new|extend|question>

var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
    return value
}
let limit = option("--limit").flatMap(Int.init)
let onlyKind = option("--kind")
let verbose = arguments.contains("--verbose")
arguments.removeAll { $0 == "--verbose" }

if arguments.first == "edit" {
    await runEdits()
    exit(0)
}

let model: any SkillRouterModel
switch arguments.first ?? "apple" {
case "claude":
    guard case .success(let path) = ClaudeLocator.find() else {
        print("Claude Code isn't installed.")
        exit(1)
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quickly-eval")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    model = ClaudeRouterModel(claude: ClaudeCLI(executable: path, workingDirectory: folder), model: arguments.dropFirst().first ?? "haiku")
case "ollama":
    guard let name = arguments.dropFirst().first else {
        print("Name a model: quickly-eval ollama llama3.1:8b")
        exit(1)
    }
    model = OllamaRouterModel(model: name)
default:
    if let reason = AppleRouterModel.unavailableReason {
        print(reason)
        exit(1)
    }
    model = AppleRouterModel()
}

var cases = evalCases
if let onlyKind { cases = cases.filter { $0.kind == onlyKind } }
if let limit { cases = Array(cases.prefix(limit)) }

struct Tally {
    var total = 0
    var skillRight = 0
    var reuseCases = 0
    var argumentsRight = 0
    var shouldNotReuse = 0
    var falseReuse = 0
    var errors = 0
}

var tally = Tally()
var byKind: [String: (right: Int, total: Int)] = [:]
var times: [Double] = []
var misses: [String] = []

let library = StarterLibrary.skills + evalExtraSkills
print("Model: \(model.name)   Cases: \(cases.count)   Skills: \(library.count)\n")

for test in cases {
    // As the app does: a request for a widget is a request for what it shows.
    let request = SkillRouter.widgetCore(of: test.request) ?? test.request
    let candidates = SkillRouter.candidates(for: request, in: library)
    let started = Date()
    let routed: Routed
    var raw = ""
    do {
        let decision = try await model.route(request: request, candidates: candidates)
        raw = "\(decision.decision.rawValue) \(decision.skillID) \(decision.arguments) \(String(format: "%.2f", decision.confidence))"
        routed = SkillRouter.resolve(decision, request: request, candidates: candidates)
    } catch {
        tally.errors += 1
        raw = "error: \(error)"
        routed = .build
    }
    times.append(Date().timeIntervalSince(started))
    tally.total += 1

    var skillRight = false
    var note = ""
    let expectsReuse = !["build", "answer"].contains(test.expected) && !test.expected.hasPrefix("extend:")
    if expectsReuse {
        tally.reuseCases += 1
        if case .reuse(let id, let got, _, _) = routed, id == test.expected {
            skillRight = true
            let gotText = got.mapValues(\.text).filter { !test.optional.contains($0.key) }
            // Text arguments are judged loosely: the same words, any case.
            let same = gotText.count == test.arguments.count && test.arguments.allSatisfy { name, value in
                let got = gotText[name]?.lowercased().trimmingCharacters(in: .punctuationCharacters) ?? ""
                // "episode 12" for "12": the request's own words around the value are fine.
                return got == value.lowercased() || got.hasSuffix(" " + value.lowercased())
            }
            if same { tally.argumentsRight += 1 } else { note = "arguments \(gotText) expected \(test.arguments)" }
        } else {
            note = "expected \(test.expected)"
        }
    } else {
        tally.shouldNotReuse += 1
        if case .reuse = routed {
            tally.falseReuse += 1
            note = "FALSE REUSE, expected \(test.expected)"
        } else {
            switch (test.expected, routed) {
            case ("build", .build), ("answer", .answer): skillRight = true
            case (let expected, .extend(let id)) where expected == "extend:" + id: skillRight = true
            case (let expected, .build) where expected.hasPrefix("extend:"): skillRight = true
            default: note = "expected \(test.expected)"
            }
        }
    }
    if skillRight { tally.skillRight += 1 }
    byKind[test.kind, default: (0, 0)].total += 1
    if skillRight { byKind[test.kind, default: (0, 0)].right += 1 }
    if !note.isEmpty { misses.append("  \(test.request)\n      \(note)\n      model said: \(raw)") }
    if verbose { print(skillRight && note.isEmpty ? "ok  " : "MISS", test.request, "->", raw) }
}

func percent(_ part: Int, _ whole: Int) -> String {
    whole == 0 ? "n/a" : String(format: "%.1f%%", Double(part) / Double(whole) * 100)
}
times.sort()
let p95 = times.isEmpty ? 0 : times[min(times.count - 1, Int(Double(times.count) * 0.95))]
let median = times.isEmpty ? 0 : times[times.count / 2]

print("")
print("Correct decision     \(percent(tally.skillRight, tally.total))   (\(tally.skillRight) of \(tally.total); keep if 95% or more)")
print("Correct arguments    \(percent(tally.argumentsRight, tally.reuseCases))   (\(tally.argumentsRight) of \(tally.reuseCases) reuse cases; keep if 95% or more)")
print("False reuse          \(percent(tally.falseReuse, tally.shouldNotReuse))   (\(tally.falseReuse) of \(tally.shouldNotReuse) that should not reuse; keep if 2% or less)")
print(String(format: "Time to answer       median %.2f s, 95th percentile %.2f s   (keep if 1 s or less)", median, p95))
if tally.errors > 0 { print("Errors               \(tally.errors)") }
print("\nBy kind:")
for kind in byKind.keys.sorted() {
    print("  \(kind.padding(toLength: 12, withPad: " ", startingAt: 0)) \(percent(byKind[kind]!.right, byKind[kind]!.total))  (\(byKind[kind]!.right) of \(byKind[kind]!.total))")
}
if !misses.isEmpty {
    print("\nMisses:")
    for miss in misses { print(miss) }
}

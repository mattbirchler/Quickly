import Foundation
import Testing
@testable import QuicklyKit

@Suite struct SkillAPITests {
    private func service(_ auth: APIConnection.Auth = .bearer) throws -> APIConnection {
        try .init(name: "Reports", docs: "https://example.org/docs", origin: "https://api.example.org/",
                  auth: auth, topics: "downloads, open items")
    }

    private func route(_ path: String, method: SkillAPI.Method = .GET) -> SkillAPI {
        SkillAPI(name: "summary", connection: "Reports", method: method, path: path)
    }

    @Test func parametersCannotChangeHostRouteOrQueryStructure() throws {
        let endpoint = route("/v1/projects/{id}/issues?q={search}&page={page}")
        let value = try endpoint.resolve(["id": .integer(12), "search": .string("r&b + # café"), "page": .integer(3)])
        #expect(value == "/v1/projects/12/issues?q=r%26b%20%2B%20%23%20caf%C3%A9&page=3")
        let request = try service().request(path: value, key: "sample-token")
        #expect(request.url?.absoluteString == "https://api.example.org" + value)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sample-token")
        for path in ["//other.net", "https://other.net", "/api/../secrets", "/%2e%2e", "/{bad-name}", "/x#fragment", "/x\\y"] {
            #expect(!route(path).valid)
        }
        for id in ["", "..", ".", "../x", "x/y", "a%2Fb", "a\\b"] {
            #expect(throws: APIProblem.self) { try route("/projects/{id}").resolve(["id": .string(id)]) }
        }
        #expect(throws: APIProblem.self) { try endpoint.resolve([:]) }
        #expect(throws: APIProblem.self) { try route("/v1").resolve(["extra": .integer(1)]) }
    }

    @Test func credentialsStayInApprovedHeaders() throws {
        let token = "test123"
        for auth in APIConnection.Auth.allCases {
            let config = try service(auth)
            let request = try config.request(path: "/items", key: token)
            #expect(!String(decoding: try JSONEncoder().encode(config), as: UTF8.self).contains(token))
            #expect(request.url?.absoluteString == "https://api.example.org/items")
            #expect(request.value(forHTTPHeaderField: "X-API-Key") == (auth == .key ? token : nil))
            #expect(request.value(forHTTPHeaderField: "Authorization") == (auth == .bearer ? "Bearer " + token : auth == .authorization ? token : nil))
        }
        for url in ["http://example.org", "https://user@example.org", "https://example.org?token=1", "https://example.org/#x", "https://example.org/path"] {
            #expect(throws: APIProblem.self) { try APIConnection(name: "Test", docs: "https://example.org", origin: url, auth: .key) }
        }
        #expect(throws: APIProblem.self) { try service().request(path: "/ok", key: "x\nY: value") }
    }

    @Test func topicsMatchWholePhrasesAndDocsExcludeScripts() throws {
        let s = try service()
        #expect(s.matches("How many downloads did I get yesterday?"))
        #expect(s.matches("Show my open items"))
        #expect(s.matches("Reports, please"))
        #expect(!s.matches("ReportsApp"))
        let docs = "<html><script>alert('irrelevant')</script><style>body{}</style><p>GET /items/{id} lists the items for a particular project.</p></html>"
        #expect(try APIReference.documentation(Data(docs.utf8)) == "GET /items/{id} lists the items for a particular project.")
    }

    @Test func connectedPanelsRequireDeclaredRoutesAndNoDirectNetworkOrShell() throws {
        var manifest = SkillManifest(id: "status", title: "Status", description: "Check issues", runner: .panel, entry: "index.html",
                                     summaryTemplate: "Check status", examples: ["How many open items?"])
        let question = "How many open items?"
        let decision = RouterDecision(decision: .reuse, skillID: manifest.id)
        #expect(SkillRouter.resolve(decision, request: question, candidates: [manifest]) == .answer)
        manifest.requests = [route("/issues")]
        #expect(manifest.problems().isEmpty)
        #expect(SkillRouter.resolve(decision, request: question, candidates: [manifest]) == .reuse(skillID: "status", arguments: [:], missing: [], confidence: 1))
        var skill = Skill(manifest: manifest, script: "<p>ok</p>", folder: URL(fileURLWithPath: "/dev/null"))
        #expect(SkillValidator.scan(skill).level == .medium)
        skill.manifest.requests = [route("/issues", method: .POST)]
        #expect(SkillValidator.scan(skill).level == .high)
        skill.extras["run.zsh"] = Data("echo 1".utf8)
        #expect(SkillValidator.syntaxProblem(of: skill) != nil)
        manifest.network = ["example.org"]
        #expect(!manifest.problems().isEmpty)
        manifest.network = nil
        manifest.requests = [route("/issues"), route("/items")]
        #expect(!manifest.problems().isEmpty)
        manifest.requests = [route("/issues")]
        manifest.runner = .zsh
        #expect(!manifest.problems().isEmpty)
    }

    @Test func pinningWidgetsKeepsExistingPinsAndOrder() throws {
        var home = LauncherHome.veil
        home.togglePin("skill:timer")
        let order = home.sections.filter(\.enabled)
        let id = UUID()
        home.toggleWidget(id)
        #expect(home.pins == ["skill:timer"])
        #expect(home.sections.filter { $0.enabled && $0.id != .widgets } == order)
        #expect(home.sections.first?.presentation == .widget)
        let restored = try JSONDecoder().decode(LauncherHome.self, from: JSONEncoder().encode(home))
        #expect(restored.widgetIDs == [id])
        home.toggleWidget(id)
        #expect(home.widgetIDs?.isEmpty == true)
    }

    @Test func widgetBridgeAndBuildContext() throws {
        let snapshot = try WidgetSnapshot(json: #"{"title":"Customers","value":"1,025","points":[0,1,3],"inputs":{"days":7}}"#)
        #expect(snapshot.points == [0,1,3])
        #expect(snapshot.inputs == ["days": .integer(7)])
        #expect(throws: APIProblem.self) { try WidgetSnapshot(json: #"{"title":"","value":"2"}"#) }
        let bridge = PanelKit.bridge(arguments: [:], isPreview: false, isWidget: true)
        #expect(bridge.contains("isWidget: true"))
        #expect(bridge.contains("preview: false"))
        #expect(bridge.contains("pinWidget()"))
        #expect(SkillBuilder.instructions.contains("quickly.request"))
        #expect(SkillBuilder.instructions.contains("connection-reference.md"))
    }

    @Test func editingPinKeepsIdentityAndRejectsStaleEditors() throws {
        let raw = #"{"id":"312a02dc-f76e-4ae3-8199-826108029954","skillID":"downloads","title":"Downloads","version":"v1","arguments":{"days":30}}"#
        let original = try JSONDecoder().decode(WidgetPin.self, from: Data(raw.utf8))
        let other = WidgetPin(skillID: "downloads", version: "v1", title: "Month", arguments: ["days": .integer(28)])
        let updated = try WidgetPin.updating([original, other], replacing: original, skillID: "downloads",
                                             version: "v2", title: "Week", arguments: ["days": .integer(7)])
        #expect(updated.pin.id == original.id)
        #expect(updated.pins == [updated.pin, other])
        #expect(updated.pin.version == "v2")
        #expect(updated.pin.arguments["days"] == .integer(7))
        for pins in [updated.pins, [other]] {
            #expect(throws: APIProblem.self) {
                try WidgetPin.updating(pins, replacing: original, skillID: "downloads",
                                       version: "v2", title: "Week", arguments: [:])
            }
        }
        #expect(throws: APIProblem.self) {
            try WidgetPin.updating([original], replacing: original, skillID: "different",
                                   version: "v2", title: "Week", arguments: [:])
        }
    }

    @Test func ordinaryPinsReuseOnlyTheMatchingVariant() throws {
        let first = try WidgetPin.updating([], replacing: nil, skillID: "stats", version: "v1",
                                           title: "Month", arguments: ["days": .integer(30)])
        let second = try WidgetPin.updating(first.pins, replacing: nil, skillID: "stats", version: "v1",
                                            title: "Week", arguments: ["days": .integer(7)])
        #expect(second.pins.count == 2)
        let refreshed = try WidgetPin.updating(second.pins, replacing: nil, skillID: "stats", version: "v2",
                                               title: "Month", arguments: first.pin.arguments)
        #expect(refreshed.pins == [refreshed.pin, second.pin])
        #expect(refreshed.pin.id == first.pin.id)
    }
}

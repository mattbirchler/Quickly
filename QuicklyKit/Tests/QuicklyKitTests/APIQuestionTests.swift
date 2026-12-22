import Foundation
import Testing
@testable import QuicklyKit

@Suite struct APIQuestionTests {
    let services = [
        try! APIConnection(name: "Podcasts", docs: "https://example.org/docs", origin: "https://api.example.org", auth: .bearer),
        try! APIConnection(name: "Other", docs: "https://other.org/docs", origin: "https://other.org", auth: .key)
    ]
    let question = "How many Comfort Zone downloads have there been in Birchcast?"
    let payload = #"""
    {"issue":"","reads":[
      {"connection":"Podcasts","path":"/shows","inputs":[]},
      {"connection":"Podcasts","path":"/shows/{slug}/stats","inputs":[
        {"key":"slug","source":0,"collection":"shows","matchField":"title","match":"Comfort Zone","field":"slug"}
      ]}
    ]}
    """#
    let shows = Data(#"{"shows":[{"title":"A different show","slug":"other"},{"title":"comfort-zone","slug":"private-show-id"}]}"#.utf8)
    let stats = Data(#"{"all_time_downloads":123456,"total":5,"by_day":[{"downloads":2},{"downloads":3}]}"#.utf8)

    func decode(_ json: String) throws -> APIQuestion.Plan {
        try JSONDecoder().decode(APIQuestion.Plan.self, from: Data(json.utf8))
    }

    @Test func directQuestionsAndExplicitBuildsStaySeparate() {
        #expect(APIQuestion.wantsText(question))
        #expect(APIQuestion.wantsText("how many downloads did I get yesterday"))
        #expect(APIQuestion.wantsText("Could you tell me my customer total?"))
        #expect(!APIQuestion.wantsText("Can you build a panel showing views?"))
        #expect(!APIQuestion.wantsText("Create a widget that shows how many orders I have"))
        #expect(!APIQuestion.wantsText("Pin this dashboard?"))
        #expect(!APIQuestion.wantsText("what if you make a sales-chart?"))
        #expect(APIQuestion.wantsText("would you look up my orders"))
        #expect(APIQuestion.wantsText("which chart did I make?"))
        #expect(!APIQuestion.wantsText("can you turn off wifi"))
        #expect(!APIQuestion.wantsText("can you"))
        #expect(!APIQuestion.wantsText(""))
    }

    @Test func resolvesAnAccountNameLocallyAndRendersTheSelectedValue() throws {
        let plan = try decode(payload)
        try plan.validate(services: services)
        #expect(try plan.path(for: 0, responses: []) == "/shows")
        #expect(try plan.path(for: 1, responses: [shows]) == "/shows/private-show-id/stats")
        let prompt = try APIQuestion.answerRequest(question, plan: plan, responses: [shows, stats])
        #expect(prompt.prompt.contains("all_time_downloads:number"))
        #expect(!prompt.prompt.contains("private-show-id"))
        #expect(!prompt.prompt.contains("A different show"))
        #expect(!prompt.prompt.contains("123456"))
        let format = #"{"template":"{0} overall and {1} in the selected period.","issue":"","values":[{"source":1,"field":"all_time_downloads","operation":"value","collection":"","matchField":"","match":""},{"source":1,"field":"by_day.*.downloads","operation":"sum","collection":"","matchField":"","match":""}]}"#
        let answer = try JSONDecoder().decode(APIQuestion.Answer.self, from: Data(format.utf8))
        #expect(try answer.render([shows, stats]) == "\(123456.formatted()) overall and 5 in the selected period.")
        #expect(throws: APIProblem.self) { try answer.render([shows, shows]) }
    }

    @Test func neverGuessesOrSendsAnotherServicesData() throws {
        let plan = try decode(payload)
        let ambiguous = Data(#"{"shows":[{"title":"Comfort zone","slug":"a"},{"title":"Comfort Zone","slug":"b"}]}"#.utf8)
        #expect(throws: APIProblem.self) { try plan.path(for: 1, responses: [ambiguous]) }
        #expect(throws: APIProblem.self) { try plan.path(for: 1, responses: [Data(#"{"shows":[]}"#.utf8)]) }
        #expect(throws: APIProblem.self) { try plan.validate(services: []) }
        for bad in ["//elsewhere.net", "/../../admin", "/items/{undeclared}", "https://elsewhere.net/items"] {
            #expect(throws: APIProblem.self) { try decode(payload.replacingOccurrences(of: "/shows\"", with: bad + "\"")).validate(services: services) }
        }
        let cross = payload.replacingOccurrences(of: #""Podcasts","path":"/shows""#, with: #""Other","path":"/shows""#)
        #expect(throws: APIProblem.self) { try decode(cross).validate(services: services) }
    }

    @Test func schemaAndToolsAreRestrictedForBothStages() throws {
        let plan = try decode(payload)
        let requests = [APIQuestion.planRequest(question, documentation: "public example"),
                        try APIQuestion.answerRequest(question, plan: plan, responses: [shows, stats])]
        for request in requests {
            let schema = try #require(request.schema)
            let parsed = try JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any]
            #expect(parsed?["additionalProperties"] as? Bool == false)
            let tools = try #require(request.arguments.firstIndex(of: "--tools"))
            #expect(request.arguments[tools + 1].isEmpty)
            #expect(request.arguments.contains("--no-session-persistence"))
        }
    }
}

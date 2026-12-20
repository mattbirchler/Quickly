import Foundation
import Testing
@testable import QuicklyKit

@Suite struct ConnectionOnboardingTests {
    @Test func endpointCanBeSavedWithoutDocumentationOrAnAccount() throws {
        let service = try APIConnection(name: "Reports", endpoint: " https://api.example.org:8443/v2/orders ", auth: .none)
        #expect(service.endpoint == "https://api.example.org:8443/v2/orders")
        #expect(service.origin == "https://api.example.org:8443")
        #expect(service.docs.isEmpty)
        #expect(service.referenceHeader.contains("Endpoint: https://api.example.org:8443/v2/orders"))
        let request = try service.request(path: "/v2/orders", key: "")
        #expect(request.url?.absoluteString == service.endpoint)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(try APIConnection(name: "Orders", endpoint: "https://api.example.org/", auth: .key).endpoint == "https://api.example.org")
    }

    @Test func existingConnectionsKeepIdentityWhenEdited() throws {
        let legacy = #"{"name":"Store","id":"DD5F75ED-D6E9-45B3-8362-40A6DC37D930","docs":"https://example.org/docs","origin":"https://api.example.org","auth":"Bearer","topics":"sales"}"#
        let original = try JSONDecoder().decode(APIConnection.self, from: Data(legacy.utf8))
        #expect(original.endpoint == original.origin)
        #expect(original.overview == nil && original.examples == nil)
        let service = try original.described(overview: "  Compare orders.  ", examples: "Check returns.\n\n  Review sales.\r\n",
                                             topics: "orders, sales", docs: original.docs)
        #expect(service.overview == "Compare orders.")
        #expect(service.examples == ["Check returns.", "Review sales."])
        #expect(service.id == original.id)
        #expect(service.auth == original.auth)
        #expect(service.origin == original.origin)
        #expect(service.referenceHeader.contains("Compare orders."))
        #expect(service.referenceHeader.contains("Review sales."))
        #expect(try JSONDecoder().decode(APIConnection.self, from: JSONEncoder().encode(service)) == service)
        #expect(service.isLabel("Store"))
        #expect(service.isLabel(" SALES "))
        #expect(!service.isLabel("How many orders yesterday?"))
        #expect(service.matches("How many orders yesterday?"))
        #expect(!service.matches("Check returns."))
    }

    @Test func unsafeAddressesAreRejectedBeforeSaving() throws {
        for address in ["http://example.org", "https://name:key@example.org", "https://example.org?token=secret",
                        "https://example.org//other.example", "https://example.org#token", ""] {
            #expect(throws: APIProblem.self) { try APIConnection(name: "Store", endpoint: address, auth: .none) }
        }
        let service = try APIConnection(name: "Store", endpoint: "https://api.example.org", auth: .key)
        #expect(throws: APIProblem.self) {
            try service.described(overview: "", examples: "", topics: "", docs: "https://example.org/docs?token=example")
        }
    }

    @Test func suggestionsUseOnlyDocumentationAndNoTools() throws {
        let request = APIReference.suggestionRequest(documentation: "Public documentation")
        #expect(request.prompt == "Public documentation")
        let tools = try #require(request.arguments.firstIndex(of: "--tools"))
        #expect(request.arguments[tools + 1] == "")
        #expect(request.arguments.contains("--no-session-persistence"))
        let schema = try #require(request.schema)
        let json = try JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any]
        #expect(json?["required"] as? [String] == ["overview", "examples"])
    }
}

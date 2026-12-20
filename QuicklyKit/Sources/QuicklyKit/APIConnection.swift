import Foundation

public struct APIProblem: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ reason: String) { errorDescription = reason }
}

/// Only public configuration is Codable. Each credential is bound to a specific
/// connection, host and auth scheme in the app's Keychain.
public struct APIConnection: Identifiable, Codable, Sendable, Equatable {
    public enum Auth: String, Codable, Sendable, CaseIterable {
        case bearer = "Bearer", key = "X-API-Key", authorization = "Authorization", none = "None"
    }
    public let id: UUID
    public let name: String
    public private(set) var docs: String
    public let origin: String
    public let auth: Auth
    public private(set) var topics: String
    // Optional fields keep previously saved connections and their Keychain IDs valid.
    private var endpointPath: String?
    public private(set) var overview: String?
    public private(set) var examples: [String]?

    public var endpoint: String { origin + (endpointPath ?? "") }

    /// A versioned base or specific resource is useful context for Claude.
    /// Requests still use origin-relative paths, never a second copy of the prefix.
    public init(name: String, endpoint: String, docs: String = "", auth: Auth) throws {
        let url = try Self.https(endpoint.trimmingCharacters(in: .whitespacesAndNewlines))
        let path = url.path(percentEncoded: true)
        guard !path.hasPrefix("//"), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw APIProblem("Enter a valid HTTPS endpoint.")
        }
        parts.path = ""
        guard let root = parts.string else { throw APIProblem("Enter a valid HTTPS endpoint.") }
        try self.init(name: name, docs: docs.trimmingCharacters(in: .whitespacesAndNewlines), origin: root, auth: auth)
        endpointPath = path == "/" || path.isEmpty ? nil : path
    }

    public func described(overview: String, examples: String, topics: String, docs: String) throws -> Self {
        var copy = self
        copy.docs = docs.trimmingCharacters(in: .whitespacesAndNewlines)
        if !copy.docs.isEmpty { _ = try Self.https(copy.docs) }
        let summary = overview.trimmingCharacters(in: .whitespacesAndNewlines)
        let uses = examples.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard summary.count <= 1000, uses.count <= 10, uses.allSatisfy({ $0.count <= 240 }) else {
            throw APIProblem("Keep the description under 1,000 characters and add up to ten examples of 240 characters each.")
        }
        copy.overview = summary.isEmpty ? nil : summary
        copy.examples = uses.isEmpty ? nil : uses
        copy.topics = topics.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    public var referenceHeader: String {
        var lines = ["Connection: \(name)", "Origin: \(origin)", "Endpoint: \(endpoint)"]
        if !docs.isEmpty { lines.append("Reference: " + docs) }
        if let overview { lines.append("Description: " + overview) }
        if let examples { lines.append("Example uses (context only): " + examples.joined(separator: " | ")) }
        return lines.joined(separator: "\n")
    }

    public init(name: String, docs: String, origin: String, auth: Auth, topics: String = "") throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.range(of: #"^[a-zA-Z][a-zA-Z0-9 _-]{0,47}$"#, options: .regularExpression) != nil else { throw APIProblem("Give the connection a short name.") }
        if !docs.isEmpty { _ = try Self.https(docs) }
        let address = try Self.https(origin)
        guard address.path.isEmpty || address.path == "/" else {
            throw APIProblem("Use just the API origin, such as https://api.example.com.")
        }
        let root = address.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.id = UUID()
        self.name = name
        self.docs = docs
        self.origin = root
        self.auth = auth
        self.topics = topics
    }

    /// Entering just a connection name or keyword opens the catalog. It
    /// isn't a request to create or run something.
    public func isLabel(_ text: String) -> Bool {
        ([name] + topics.components(separatedBy: ",")).contains { label in
            let term = label.trimmingCharacters(in: .whitespacesAndNewlines)
            return !term.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(term) == .orderedSame
        }
    }

    public func matches(_ text: String) -> Bool {
        let words = " " + text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        return ([name] + topics.components(separatedBy: ",")).contains { topic in
            let term = topic.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            return !term.isEmpty && words.contains(" " + term + " ")
        }
    }

    public static func https(_ text: String) throws -> URL {
        guard let url = URL(string: text, encodingInvalidCharacters: false), url.scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.fragment == nil, url.query == nil, !text.contains("\\") else {
            throw APIProblem("Enter a public HTTPS address without credentials, query or fragment.")
        }
        return url
    }

    public func request(path: String, key: String) throws -> URLRequest {
        let base = try Self.https(origin)
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"),
              path.utf8.count <= 2048, path.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              let url = URL(string: origin + path, encodingInvalidCharacters: false),
              url.host == base.host, url.port == base.port, url.user == nil, url.password == nil,
              url.fragment == nil else { throw APIProblem("Use an encoded path on the connected API, starting with /.") }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if auth != .none {
            guard !key.isEmpty, key.utf8.allSatisfy({ $0 >= 32 && $0 < 127 }) else {
                throw APIProblem("Enter a valid API key in Connections.")
            }
            request.setValue(auth == .bearer ? "Bearer " + key : key,
                             forHTTPHeaderField: auth == .key ? "X-API-Key" : "Authorization")
        }
        return request
    }
}

public enum APIClient {
    // No ambient cookies, credential storage, browser session or cross-host redirects.
    private final class Direct: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    public static func fetch(_ request: URLRequest, limit: Int = 4_000_000) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config, delegate: Direct(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200...299: break
        case 300...399: throw APIProblem("Redirect blocked. Use the final HTTPS address.")
        case 401: throw APIProblem("Key rejected. Check the API key or replace it in Connections.")
        case 403: throw APIProblem("Access denied. Check the token’s scopes and permissions.")
        case 404: throw APIProblem("Not found. Check the endpoint and account access.")
        case 429: throw APIProblem("Rate limit reached. Try again later.")
        default: throw APIProblem("The service returned HTTP \(code).")
        }
        let tooLarge = APIProblem("Response too large. Try a smaller range or a more specific endpoint.")
        guard response.expectedContentLength <= limit else { throw tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw tooLarge }
            data.append(byte)
        }
        return data
    }
}

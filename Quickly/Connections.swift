import AppKit
import Observation
import QuicklyKit
import Security

private enum APIKeys {
    nonisolated static func item(_ service: APIConnection) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Quickly · \(service.origin) · \(service.auth.rawValue)",
         kSecAttrAccount as String: service.id.uuidString]
    }

    nonisolated static func read(_ service: APIConnection) throws -> String {
        guard service.auth != .none else { return "" }
        var query = item(service)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            throw APIProblem("Can’t read the key for \(service.name). Replace it in Connections.")
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ key: String, for service: APIConnection) throws {
        guard service.auth != .none else { return }
        _ = try service.request(path: "/", key: key)
        var query = item(service)
        let value = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecSuccess { return }
        query[kSecValueData as String] = Data(key.utf8)
        query[kSecAttrLabel as String] = "Quickly • " + service.name
        guard status == errSecItemNotFound, SecItemAdd(query as CFDictionary, nil) == errSecSuccess else {
            throw APIProblem("Keychain couldn’t save this key.")
        }
    }

    static func remove(_ service: APIConnection) throws {
        guard service.auth != .none else { return }
        let status = SecItemDelete(item(service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIProblem("Couldn’t delete the key from Keychain.") }
    }
}

@Observable final class Connections {
    static let shared = Connections()
    private static let key = "apiConnections"
    private(set) var services: [APIConnection] = (try? JSONDecoder().decode([APIConnection].self,
        from: UserDefaults.standard.data(forKey: key) ?? Data())) ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(services), forKey: Self.key) }
    }
    var openID: UUID?
    var incoming = ""
    private var approving = false

    func save(_ service: APIConnection, key: String) throws {
        guard !services.contains(where: { $0.id != service.id && $0.name.lowercased() == service.name.lowercased() }) else {
            throw APIProblem("That name is already connected.")
        }
        try APIKeys.save(key.trimmingCharacters(in: .whitespacesAndNewlines), for: service)
        if services.contains(where: { $0.id == service.id }) { revoke(service) }
        else { services.insert(service, at: 0) }
    }

    /// Changing descriptive metadata never writes a key, changes the approved
    /// origin or creates another entry for a service already used by skills.
    func updateDetails(_ service: APIConnection) throws {
        guard let index = services.firstIndex(where: { $0.id == service.id }),
              services[index].origin == service.origin, services[index].auth == service.auth else {
            throw APIProblem("This connection is no longer available.")
        }
        services[index] = service
    }

    func remove(_ service: APIConnection) throws {
        try APIKeys.remove(service)
        revoke(service)
        services.removeAll { $0.id == service.id }
    }

    private func grantKey(_ service: APIConnection) -> String { "apiGrants." + service.id.uuidString }

    func revoke(_ service: APIConnection) {
        UserDefaults.standard.removeObject(forKey: grantKey(service))
        SkillWidgets.shared.invalidate()
    }

    func matching(_ question: String) -> [APIConnection] { services.filter { $0.matches(question) } }

    func references(for request: String, skill: Skill?, selected: [APIConnection]?) -> [APIConnection] {
        if let selected { return selected }
        let names = Set(skill?.manifest.requests?.map(\.connection) ?? [])
        return services.filter { names.contains($0.name) || $0.matches(request) }
    }

    nonisolated static func documentation(at address: String) async throws -> String {
        let url = try APIConnection.https(address)
        let data = try await APIClient.fetch(URLRequest(url: url))
        return try APIReference.documentation(data)
    }

    /// Reference material is only prepared when the user asks a question or
    /// requests a skill. Public docs requests never carry the account key.
    nonisolated static func reference(for services: [APIConnection]) async throws -> String {
        var reference = ""
        for service in services {
            reference += "\n" + service.referenceHeader + "\n"
            if !service.docs.isEmpty { reference += try await documentation(at: service.docs) + "\n" }
        }
        return reference
    }

    static func suggestDetails(docs: String) async throws -> APIReference.Suggestions {
        let text = try await documentation(at: docs)
        try Task.checkCancellation()
        let path = try await ClaudeService.shared.locate().get()
        try Task.checkCancellation()
        let cli = ClaudeCLI(executable: path, workingDirectory: AppDelegate.supportFolder.appendingPathComponent("claude"))
        let reply = try await cli.run(APIReference.suggestionRequest(documentation: text)).get()
        return try reply.decode(APIReference.Suggestions.self)
    }

    private func approve(_ endpoint: SkillAPI, service: APIConnection, session: PanelSession, path: String, body: String?) throws {
        let reads = endpoint.method == .GET
        let key = grantKey(service)
        let fingerprint = session.apiVersion
        let grants = UserDefaults.standard.stringArray(forKey: key) ?? []
        if session.mode == .temporary {
            guard reads, let window = session.window, !approving else { throw APIProblem("Read unavailable.") }
            approving = true
            defer { approving = false }
            let alert = NSAlert()
            alert.messageText = "Allow this one read from “\(service.name)”?"
            alert.informativeText = "GET \(service.origin)\(path)\nThis temporary panel won’t remember permission."
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "Allow Once")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertSecondButtonReturn, session.window === window,
                  services.contains(service) else { throw APIProblem("Request cancelled.") }
            return
        }
        if reads && grants.contains(fingerprint) { return }
        guard session.mode == .live, !approving, session.window != nil else {
            throw APIProblem("Open the skill to approve access to \(service.name).")
        }
        approving = true
        defer { approving = false }
        let alert = NSAlert()
        alert.messageText = reads ? "Allow “\(session.skill.manifest.title)” to read \(service.name)?" : "Send this \(endpoint.method.rawValue) request to \(service.name)?"
        let routes = (session.skill.manifest.requests ?? []).filter { $0.connection == service.name && $0.method == .GET }
        let info = reads ? "This version can read these routes with variable inputs, including during widget refresh. The panel can combine data across its approved connections."
                         : "This may change your account. Approve only this request from “\(session.skill.manifest.title)”."
        alert.informativeText = service.origin + "\n\n" + info
        let detail = reads ? routes.map { "GET " + $0.path }.joined(separator: "\n") :
            endpoint.method.rawValue + " " + path + "\n\n" + (body ?? "")
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 410, height: reads ? 94 : 200)
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            view.string = detail
        }
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: reads ? "Allow Reads" : "Send Once").hasDestructiveAction = !reads
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn, session.window != nil, services.contains(service) else {
            throw APIProblem("Request cancelled.")
        }
        if reads { UserDefaults.standard.set(grants + [fingerprint], forKey: key) }
    }

    // Question permissions apply only to matching GET templates. They do
    // not grant any access to generated skills or their widgets.
    func permitsQuestion(_ read: APIQuestion.Plan.Read) -> Bool {
        guard let service = services.first(where: { $0.name == read.connection }) else { return false }
        return UserDefaults.standard.stringArray(forKey: grantKey(service))?.contains("question:" + read.path) == true
    }

    func allowQuestions(_ reads: [APIQuestion.Plan.Read]) {
        for read in reads {
            guard let service = services.first(where: { $0.name == read.connection }) else { continue }
            let key = grantKey(service)
            var grants = UserDefaults.standard.stringArray(forKey: key) ?? []
            let permission = "question:" + read.path
            if !grants.contains(permission) { grants.append(permission) }
            UserDefaults.standard.set(grants, forKey: key)
        }
    }

    func readForQuestion(_ service: APIConnection, path: String) async throws -> Data {
        guard services.contains(service) else { throw APIProblem("Connection removed.") }
        let key = try await Task.detached { try APIKeys.read(service) }.value
        try Task.checkCancellation()
        guard services.contains(service) else { throw APIProblem("Connection removed.") }
        let data = try await APIClient.fetch(service.request(path: path, key: key))
        guard services.contains(service), key.isEmpty || data.range(of: Data(key.utf8)) == nil else {
            throw APIProblem("The response could not be displayed safely.")
        }
        return data
    }

    func send(_ message: [String: Any], from session: PanelSession) async throws -> String {
        guard session.mode == .live || session.mode == .widget || session.mode == .temporary,
              let name = message["request"] as? String, let endpoint = session.skill.manifest.requests?.first(where: { $0.name == name }),
              session.skill.panelScript == nil, session.skill.manifest.network?.isEmpty != false,
              session.mode == .live || endpoint.method == .GET else {
            throw APIProblem("Request unavailable here. Check the manifest and preview mode.")
        }
        guard let service = services.first(where: { $0.name == endpoint.connection }) else {
            throw APIProblem("Connect “\(endpoint.connection)” in Quickly Settings.")
        }
        let params = message["params"] as? String ?? "{}"
        guard params.utf8.count < 8192 else { throw APIProblem("Too many request parameters.") }
        let path = try endpoint.resolve(JSONDecoder().decode([String: SkillValue].self, from: Data(params.utf8)))
        let body = message["body"] as? String
        if let body {
            guard endpoint.method != .GET, body.utf8.count <= 64 * 1024,
                  (try? JSONSerialization.jsonObject(with: Data(body.utf8))) != nil else {
                throw APIProblem("Only writes accept a JSON object or array up to 64 KB.")
            }
        }
        _ = try service.request(path: path, key: "validation")
        try approve(endpoint, service: service, session: session, path: path, body: body)
        let key = try await Task.detached { try APIKeys.read(service) }.value
        guard !session.isFinished, services.contains(service) else { throw APIProblem("Connection closed.") }
        if endpoint.method == .GET, session.mode != .temporary,
           !(UserDefaults.standard.stringArray(forKey: grantKey(service)) ?? []).contains(session.apiVersion) {
            throw APIProblem("Access was revoked.")
        }
        var request = try service.request(path: path, key: key)
        request.httpMethod = endpoint.method.rawValue
        if let body {
            request.httpBody = Data(body.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let response = try await APIClient.fetch(request)
        guard !session.isFinished, services.contains(service) else { throw APIProblem("Connection closed.") }
        if response.isEmpty { return "null" }
        let text = String(decoding: response, as: UTF8.self)
        guard key.isEmpty || !text.contains(key) else { throw APIProblem("The service echoed a credential. Response withheld.") }
        return text
    }
}

import Foundation

struct Backend: Sendable {
    let url: URL, key: String
    static let website = URL(string: "https://kjsegovi.github.io/CookBook/")!
    static let current: Backend = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let text = info["CookBookURL"] as? String, let url = URL(string: text), let key = info["CookBookKey"] as? String else {
            fatalError("CookBookURL and CookBookKey are missing from the build settings.")
        }
        return Backend(url: url, key: key)
    }()
}

enum ServerError: Error, Equatable {
    case wrongPassword, unconfirmedEmail
    /// The saved sign-in no longer works. The recipes on this phone are kept.
    case signedOut
    case offline
    case server(Int)
    case unreadable
    /// The database will never accept this change as it is.
    case invalid
    /// The server explained what was wrong, in words meant for the person.
    case explained(String)

    var message: String {
        switch self {
        case .wrongPassword: "That email and password didn’t match. Please try again."
        case .unconfirmedEmail: "This login isn’t confirmed yet. Confirm it in Supabase, then try again."
        case .signedOut: "Please sign in again to open your cookbook."
        case .offline: "HealthyTracking can’t be reached. Check your connection."
        case .server: "HealthyTracking is busy right now. Please try again."
        case .unreadable: "The answer couldn’t be read. Please try again."
        case .invalid: "That couldn’t be saved."
        case .explained(let text): text
        }
    }
}

/// Sends one request. Replaced by a scripted one in tests.
protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}
struct WebTransport: Transport {
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: settings)
    }()
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await Self.session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw ServerError.offline
        }
    }
}

struct Session: Codable, Equatable, Sendable {
    var accessToken: String, refreshToken: String, expiresAt: Date, userID: String, email: String
}
protocol SessionVault: Sendable {
    func load() -> Session?
    func save(_ session: Session?)
}
/// Stored only on this phone, and never included in backups to another one.
struct KeychainVault: SessionVault {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "CookBook sign-in", kSecAttrAccount as String: "session"]
    }
    func load() -> Session? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }
    func save(_ session: Session?) {
        SecItemDelete(query as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        SecItemAdd(query.merging([kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
    }
}

/// Holds the sign-in and renews it. A refresh token works once, so renewals never overlap.
actor SessionKeeper {
    private let backend: Backend, transport: any Transport, vault: any SessionVault
    private(set) var session: Session?
    private var renewal: Task<Session, any Error>?

    init(backend: Backend, transport: any Transport, vault: any SessionVault) {
        (self.backend, self.transport, self.vault) = (backend, transport, vault)
        session = vault.load()
    }

    func signIn(email: String, password: String) async throws -> Session {
        let new = try await grant("password", ["email": email, "password": password])
        keep(new)
        return new
    }
    /// Forgets the sign-in here first, then tells the server if it can be reached.
    func signOut() async {
        guard let old = session else { return }
        forget()
        var request = request("auth/v1/logout", query: "scope=local")
        request.setValue("Bearer " + old.accessToken, forHTTPHeaderField: "Authorization")
        _ = try? await transport.send(request)
    }
    func forget() { renewal = nil; keep(nil) }

    func token() async throws -> String {
        guard let session else { throw ServerError.signedOut }
        return session.expiresAt > .now.addingTimeInterval(60) ? session.accessToken : try await renew(after: session.accessToken)
    }
    /// Replaces a token the server turned down, unless another request already did.
    func renew(after stale: String) async throws -> String {
        guard let current = session else { throw ServerError.signedOut }
        if current.accessToken != stale { return current.accessToken }
        if let renewal { return try await renewal.value.accessToken }
        let task = Task { try await finishRenewal(of: current) }
        renewal = task
        return try await task.value.accessToken
    }
    private func finishRenewal(of old: Session) async throws -> Session {
        do {
            let new = try await grant("refresh_token", ["refresh_token": old.refreshToken])
            // Someone signed out, or in as another person, while this was running.
            guard session == old else { throw ServerError.signedOut }
            renewal = nil
            keep(new)
            return new
        } catch {
            if session == old {
                renewal = nil
                if error as? ServerError == .signedOut { keep(nil) }
            }
            throw error
        }
    }

    private func keep(_ new: Session?) { session = new; vault.save(new) }
    private func request(_ path: String, query: String) -> URLRequest {
        var request = URLRequest(url: URL(string: path + "?" + query, relativeTo: backend.url.appending(path: "/"))!)
        request.httpMethod = "POST"
        request.setValue(backend.key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }
    private func grant(_ type: String, _ body: [String: String]) async throws -> Session {
        var request = request("auth/v1/token", query: "grant_type=" + type)
        request.httpBody = try JSONEncoder().encode(body)
        let (data, status) = try await transport.send(request)
        struct Answer: Decodable {
            struct User: Decodable { let id: String, email: String? }
            let access_token: String, refresh_token: String, expires_in: Double, user: User
        }
        struct Refusal: Decodable { let error_code: String? }
        guard status == 200 else {
            guard [400, 401, 403].contains(status) else { throw ServerError.server(status) }
            if type == "refresh_token" { throw ServerError.signedOut }
            throw (try? JSONDecoder().decode(Refusal.self, from: data))?.error_code == "email_not_confirmed" ? ServerError.unconfirmedEmail : .wrongPassword
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw ServerError.unreadable }
        return Session(accessToken: answer.access_token, refreshToken: answer.refresh_token, expiresAt: .now.addingTimeInterval(answer.expires_in),
                       userID: answer.user.id, email: answer.user.email ?? "")
    }
}

/// The calls this app makes. The cookbook is shared at home; the health log belongs to the person signed in.
struct CookbookServer: Sendable {
    let backend: Backend, transport: any Transport, keeper: SessionKeeper

    /// Brings the saved copy up to date, or reads the whole cookbook when there is none or the changes don't fit.
    @concurrent func read(since saved: SavedCookbook?) async throws -> SavedCookbook {
        if let saved {
            switch try await changes(since: saved.revision) {
            case .unchanged: return saved
            case .full(let cookbook): return cookbook
            case .delta(let base, let revision, let household, let patch):
                if let updated = saved.applying(base: base, revision: revision, household: household, patch) { return updated }
            }
        }
        guard case .full(let cookbook) = try await reply("read_cookbook", nil) else { throw ServerError.unreadable }
        return cookbook
    }
    private func changes(since revision: Int) async throws -> CookbookReply {
        do { return try await reply("read_cookbook_changes", ["since": revision]) }
        catch ServerError.server(404) { return try await reply("read_cookbook", ["known_revision": revision]) }
    }
    private func reply(_ name: String, _ input: [String: Int]?) async throws -> CookbookReply {
        let data = try await post("rest/v1/rpc/" + name, try JSONEncoder().encode(input ?? [:]))
        guard let reply = try? JSONDecoder().decode(CookbookReply.self, from: data) else { throw ServerError.unreadable }
        return reply
    }

    struct PhotoLink: Decodable, Sendable { let url: URL, fallback: URL? }
    /// Short-lived private links for up to 24 photos.
    func photoLinks(_ references: [String], _ variant: PhotoVariant) async throws -> [String: PhotoLink] {
        struct Input: Encodable { let references: [String], variant: String }
        struct Answer: Decodable { let urls: [String: PhotoLink] }
        let data = try await post("functions/v1/cookbook/photos/urls", try JSONEncoder().encode(Input(references: references, variant: variant.rawValue)))
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw ServerError.unreadable }
        return answer.urls
    }

    /// Saves this phone's changes to the person's own log and reads what changed elsewhere.
    @concurrent func syncLog(_ changes: [LogChange], goals: LogReply.Goal?, since: Int) async throws -> LogReply {
        struct Input: Encodable { let changes: [LogChange], new_goals: LogReply.Goal?, since: Int }
        let data = try await post("rest/v1/rpc/sync_health_log", try LogCoding.encoder().encode(Input(changes: changes, new_goals: goals, since: since)))
        guard let reply = try? LogCoding.decoder().decode(LogReply.self, from: data) else { throw ServerError.unreadable }
        return reply
    }

    func searchFoods(_ text: String) async throws -> [Food] {
        struct Answer: Decodable { let foods: [Food] }
        return try await ask("foods/search", ["query": text], Answer.self).foods
    }
    /// Claude works out food from a description, which may take a web search or two.
    func describeFood(_ text: String) async throws -> [DescribedFood] {
        struct Answer: Decodable { let foods: [DescribedFood] }
        return try await ask("foods/describe", ["text": text], Answer.self, timeout: 90).foods
    }
    /// Nil when neither food database knows the barcode.
    func food(barcode: String) async throws -> Food? {
        struct Answer: Decodable { let food: Food? }
        return try await ask("foods/barcode", ["code": barcode], Answer.self).food
    }
    /// The same food with all its household measures, like "1 cup" and "1 large".
    func fullFood(_ id: String) async throws -> Food? {
        struct Answer: Decodable { let food: Food? }
        return try await ask("foods/details", ["id": id], Answer.self).food
    }
    /// Looks up every ingredient, so it may take a while.
    func estimate(recipe id: String) async throws -> RecipeEstimate { try await ask("foods/estimate", ["recipeId": id], RecipeEstimate.self, timeout: 90) }

    /// Saves nutrition to the shared recipe, unless someone changed the recipe after `updatedAt`.
    func save(_ nutrition: Recipe.Nutrition, recipe id: String, updatedAt: String) async throws {
        struct Changes: Encodable { let nutrition: Recipe.Nutrition }
        struct Payload: Encodable { let recipeId: String, expectedUpdatedAt: String, changes: Changes }
        struct Input: Encodable { let type = "recipe.update", id = UUID().uuidString, response = "delta", payload: Payload }
        _ = try await post("functions/v1/cookbook/command", try JSONEncoder().encode(Input(payload: Payload(recipeId: id, expectedUpdatedAt: updatedAt, changes: Changes(nutrition: nutrition)))), explains: true)
    }
    private func ask<Answer: Decodable>(_ path: String, _ body: [String: String], _ type: Answer.Type, timeout: TimeInterval = 20) async throws -> Answer {
        let data = try await post("functions/v1/cookbook/" + path, try JSONEncoder().encode(body), explains: true, timeout: timeout)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw ServerError.unreadable }
        return answer
    }

    func post(_ path: String, _ body: Data, explains: Bool = false, timeout: TimeInterval = 20) async throws -> Data {
        var token = try await keeper.token()
        for attempt in 0..<2 {
            var request = URLRequest(url: backend.url.appending(path: path))
            request.httpMethod = "POST"
            request.httpBody = body
            request.timeoutInterval = timeout
            request.setValue(backend.key, forHTTPHeaderField: "apikey")
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let (data, status) = try await transport.send(request)
            if status == 200 { return data }
            guard Self.isDenied(status, data) else {
                struct Explanation: Decodable { let error: String }
                if explains, let text = (try? JSONDecoder().decode(Explanation.self, from: data))?.error, !text.isEmpty { throw ServerError.explained(text) }
                throw Self.isInvalid(status, data) ? ServerError.invalid : ServerError.server(status)
            }
            if attempt == 0 { token = try await keeper.renew(after: token) }
        }
        await keeper.forget()
        throw ServerError.signedOut
    }
    /// The database's own codes for bad input. Any other 400 may be passing trouble, worth another try.
    private static func isInvalid(_ status: Int, _ data: Data) -> Bool {
        struct Refusal: Decodable { let code: String? }
        guard status == 400, let code = (try? JSONDecoder().decode(Refusal.self, from: data))?.code else { return false }
        return code.hasPrefix("22") || code.hasPrefix("23")
    }
    /// 42501 is how the database says "sign in first".
    private static func isDenied(_ status: Int, _ data: Data) -> Bool {
        struct Refusal: Decodable { let code: String? }
        return status == 401 || (status == 403 && (try? JSONDecoder().decode(Refusal.self, from: data))?.code == "42501")
    }
}

import Foundation
import Testing
@testable import CookBook

private let backend = Backend(url: URL(string: "http://test.invalid")!, key: "public")

/// Remembers which requests were made.
private actor Script {
    private(set) var paths: [String] = []
    func note(_ path: String) { paths.append(path) }
    func count(_ part: String) -> Int { paths.filter { $0.contains(part) }.count }
}
private struct FakeTransport: Transport {
    let script = Script()
    let answer: @Sendable (URLRequest) async throws -> (Int, String)
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        await script.note(request.url!.absoluteString)
        let (status, text) = try await answer(request)
        return (Data(text.utf8), status)
    }
}
private final class MemoryVault: SessionVault, @unchecked Sendable {
    private let lock = NSLock(); private var value: Session?
    init(_ value: Session? = nil) { self.value = value }
    func load() -> Session? { lock.withLock { value } }
    func save(_ session: Session?) { lock.withLock { value = session } }
}
private func session(_ token: String = "old", expiresIn: TimeInterval = 3600) -> Session {
    Session(accessToken: token, refreshToken: "refresh-" + token, expiresAt: .now.addingTimeInterval(expiresIn), userID: "user", email: "qa@example.test")
}
private let grant = #"{"access_token":"new","refresh_token":"refresh-new","expires_in":3600,"user":{"id":"user","email":"qa@example.test"}}"#
private func row(_ id: String, _ title: String) -> String { #"{"id":"\#(id)","title":"\#(title)"}"# }
private func full(_ revision: Int, _ rows: String...) -> String { #"{"householdId":"home","revision":\#(revision),"state":{"recipes":[\#(rows.joined(separator: ","))],"batches":[]}}"# }
private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(type, from: Data(json.utf8)) }
private func tempFolder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory) }

struct RecipeTests {
    @Test func olderRecordsStillOpen() throws {
        let recipe = try decode(Recipe.self, #"{"id":"a","title":"Soup","category":"Dinner","image":"photo:x","servings":4,"ingredients":[{"id":"i","name":"salt","amount":null}]}"#)
        #expect(recipe.categories == ["Dinner"])
        #expect(recipe.images == ["photo:x"])
        #expect(recipe.nutrition == nil)
        #expect(recipe.ingredients.first?.amount == nil)
        #expect(try decode(Recipe.self, String(decoding: JSONEncoder().encode(recipe), as: UTF8.self)) == recipe)
    }
    @Test func amountsScaleLikeTheWebsite() {
        let line = Recipe.Ingredient(id: "i", name: "rice", amount: 1, unit: "cup", group: "", note: "", raw: "")
        #expect(line.amountText(servings: 2, original: 6)?.replacing(",", with: ".") == "0.33 cup")
        #expect(line.amountText(servings: 12, original: 6) == "2 cup")
    }
    @Test func onlyWebLinksOpen() throws {
        #expect(try decode(Recipe.self, #"{"id":"a","sourceUrl":"javascript:alert(1)"}"#).sourceLink == nil)
        #expect(try decode(Recipe.self, #"{"id":"a","sourceUrl":"https://example.com/soup"}"#).sourceLink != nil)
    }
}

struct SearchTests {
    private let library: RecipeLibrary
    init() throws {
        library = RecipeLibrary(recipes: try decode([Recipe].self, """
        [{"id":"1","title":"Crème brûlée","categories":["Dessert"],"rating":5,"prepMinutes":10,"cookMinutes":40,"createdAt":"2026-01-01"},
         {"id":"2","title":"Lemon pasta","categories":["Dinner / Pasta"],"favorite":true,"rating":3,"cookMinutes":15,"createdAt":"2026-03-01","ingredients":[{"id":"i","name":"Parmesan"}]},
         {"id":"3","title":"Dinnerware salad","categories":["Dinnerware"],"wantToTry":true,"createdAt":"2026-02-01","tags":["Quick"]}]
        """), batches: [CookedBatch(id: "b", recipeId: "1", cookedServings: 2, remaining: 0, preparedAt: "2026-02-02")])
    }
    private func ids(_ change: (inout RecipeSearch) -> Void) -> [String] { var search = RecipeSearch(); change(&search); return search.results(in: library).map(\.id) }

    @Test func findsTitlesIngredientsAndTagsWithoutAccents() {
        #expect(ids { $0.text = "creme BRULEE" } == ["1"])
        #expect(ids { $0.text = "parmesan " } == ["2"])
        #expect(ids { $0.text = "quick" } == ["3"])
    }
    @Test func parentCategoryIncludesNestedOnes() {
        #expect(library.categories == ["Dessert", "Dinner", "Dinner / Pasta", "Dinnerware"])
        #expect(ids { $0.category = "Dinner" } == ["2"])
    }
    @Test func filters() {
        #expect(ids { $0.collection = .favorites } == ["2"])
        #expect(ids { $0.collection = .wantToTry } == ["3"])
        #expect(ids { $0.collection = .cooked } == ["1"])
        #expect(ids { $0.minimumRating = 4 } == ["1"])
        #expect(ids { $0.maximumMinutes = 30 } == ["2"], "a recipe with no time set isn't a quick recipe")
    }
    @Test func sorts() {
        #expect(ids { _ in } == ["2", "3", "1"])
        #expect(ids { $0.sort = .title } == ["1", "3", "2"])
        #expect(ids { $0.sort = .rating } == ["1", "2", "3"])
    }
}

struct ChangeTests {
    private let saved: SavedCookbook
    init() throws { saved = SavedCookbook(householdId: "home", revision: 3, recipes: try decode([Recipe].self, "[\(row("a", "A")),\(row("b", "B"))]"), batches: []) }
    private func apply(base: Int = 3, _ change: String) throws -> SavedCookbook? {
        guard case .delta(let base, let revision, let household, let patch) = try decode(CookbookReply.self, #"{"householdId":"home","baseRevision":\#(base),"revision":5,"patch":{"collections":{"recipes":\#(change),"pantry":{"upsert":[{"id":"x"}],"remove":[]}}}}"#) else { return nil }
        return saved.applying(base: base, revision: revision, household: household, patch)
    }
    @Test func addsEditsAndRemoves() throws {
        let next = try #require(try apply(#"{"upsert":[\#(row("b", "B2")),\#(row("c", "C"))],"remove":["a"],"order":["c","b"]}"#))
        #expect(next.recipes.map(\.title) == ["C", "B2"])
        #expect(next.revision == 5)
    }
    @Test func changesThatDoNotFitAreRefused() throws {
        #expect(try apply(base: 2, #"{"upsert":[],"remove":[]}"#) == nil)
        #expect(try apply(#"{"upsert":[],"remove":[],"order":["a","b","missing"]}"#) == nil)
        #expect(try apply(#"{"upsert":[],"remove":[],"order":["a"]}"#) == nil)
    }
}

struct ServerTests {
    private func server(_ vault: MemoryVault, _ transport: FakeTransport) -> CookbookServer {
        CookbookServer(backend: backend, transport: transport, keeper: SessionKeeper(backend: backend, transport: transport, vault: vault))
    }
    @Test func overlappingRequestsRenewTheSignInOnce() async throws {
        let transport = FakeTransport { request in
            if request.url!.path.contains("token") { try await Task.sleep(for: .milliseconds(30)); return (200, grant) }
            return request.value(forHTTPHeaderField: "Authorization") == "Bearer new" ? (200, full(1, row("a", "A"))) : (401, "{}")
        }
        let vault = MemoryVault(session()), server = server(vault, transport)
        async let one = server.read(since: nil), two = server.read(since: nil), three = server.read(since: nil)
        #expect(try await [one, two, three].allSatisfy { $0.recipes.count == 1 })
        #expect(await transport.script.count("token") == 1)
        #expect(vault.load()?.accessToken == "new")
    }
    @Test func noConnectionKeepsTheSignIn() async throws {
        let vault = MemoryVault(session(expiresIn: -10))
        await #expect(throws: ServerError.offline) { try await server(vault, FakeTransport { _ in throw ServerError.offline }).read(since: nil) }
        #expect(vault.load() != nil)
    }
    @Test func aBusyServerKeepsTheSignIn() async throws {
        let vault = MemoryVault(session(expiresIn: -10))
        await #expect(throws: ServerError.server(503)) { try await server(vault, FakeTransport { _ in (503, "") }).read(since: nil) }
        #expect(vault.load() != nil)
    }
    @Test func aRefusedRenewalSignsOut() async throws {
        let vault = MemoryVault(session(expiresIn: -10))
        await #expect(throws: ServerError.signedOut) { try await server(vault, FakeTransport { _ in (400, "{}") }).read(since: nil) }
        #expect(vault.load() == nil)
    }
    @Test func readsEverythingWhenChangesDoNotFit() async throws {
        let transport = FakeTransport { request in
            request.url!.path.hasSuffix("changes") ? (200, #"{"householdId":"other","baseRevision":1,"revision":9,"patch":{"collections":{}}}"#) : (200, full(9, row("z", "Z")))
        }
        let old = SavedCookbook(householdId: "home", revision: 1, recipes: [], batches: [])
        #expect(try await server(MemoryVault(session()), transport).read(since: old).recipes.map(\.id) == ["z"])
    }
}

@MainActor struct KitchenTests {
    private func kitchen(_ vault: MemoryVault, _ folder: URL, _ answer: @escaping @Sendable (URLRequest) async throws -> (Int, String)) -> Kitchen {
        Kitchen(backend: backend, transport: FakeTransport(answer: answer), vault: vault, files: CookbookFiles(folder: folder), logs: LogFiles(folder: folder.appending(path: "logs")), photoFolder: folder.appending(path: "photos"))
    }
    @Test func opensSavedRecipesWithoutAConnection() async {
        let folder = tempFolder(), vault = MemoryVault()
        let first = kitchen(vault, folder) { $0.url!.path.contains("token") ? (200, grant) : (200, full(1, row("a", "Soup"))) }
        await first.start()
        #expect(first.phase == .signedOut)
        await first.signIn(email: " qa@example.test ", password: "x")
        #expect(first.library.recipes.map(\.title) == ["Soup"])

        let offline = kitchen(vault, folder) { _ in throw ServerError.offline }
        await offline.start()
        #expect(offline.phase == .open)
        #expect(offline.library.recipes.map(\.title) == ["Soup"])
        #expect(offline.problem == ServerError.offline.message)
    }
    @Test func signingOutRemovesTheSavedRecipes() async {
        let folder = tempFolder(), vault = MemoryVault(session())
        let kitchen = kitchen(vault, folder) { _ in (200, full(1, row("a", "Soup"))) }
        await kitchen.start()
        #expect(CookbookFiles(folder: folder).load("user") != nil)
        await kitchen.signOut()
        #expect(kitchen.phase == .signedOut && kitchen.library.recipes.isEmpty)
        #expect(vault.load() == nil)
        #expect(CookbookFiles(folder: folder).load("user") == nil)
    }
    @Test func wrongPasswordSaysSo() async {
        let kitchen = kitchen(MemoryVault(), tempFolder()) { _ in (400, #"{"error_code":"invalid_credentials"}"#) }
        await kitchen.start()
        await kitchen.signIn(email: "a", password: "b")
        #expect(kitchen.phase == .signedOut)
        #expect(kitchen.problem == ServerError.wrongPassword.message)
    }
}

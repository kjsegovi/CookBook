import Foundation
import Observation

/// What the screens show: who is signed in, the recipes, and whether they are up to date.
@MainActor @Observable
final class Kitchen {
    enum Phase: Equatable { case starting, signedOut, open }

    private(set) var phase = Phase.starting
    private(set) var library = RecipeLibrary()
    private(set) var email = ""
    /// Why the recipes may be out of date, or why signing in failed.
    private(set) var problem: String?
    private(set) var isRefreshing = false
    /// False until this phone has a copy of the cookbook.
    private(set) var hasCookbook = false
    /// Goes up after each good refresh, so photos that failed earlier try again.
    private(set) var refreshes = 0

    /// This person's own log. Never part of the shared cookbook.
    let diary: Diary
    /// What this iPhone shares with Apple Health. Nothing read from it leaves the phone, unless the person lets Claude see steps and workouts.
    let health: HealthLink
    /// What Claude may use, and what it changed.
    let claude: ClaudeLink
    /// Each week's set of meals, kept on this phone until the person uses it.
    let planner: MealPlanner
    /// The widgets and the watch.
    @ObservationIgnored let glances: GlanceLink
    @ObservationIgnored let photos: PhotoStore
    @ObservationIgnored private let keeper: SessionKeeper
    @ObservationIgnored let server: CookbookServer
    @ObservationIgnored private let files: CookbookFiles
    @ObservationIgnored private var saved: SavedCookbook?
    @ObservationIgnored private var userID: String?
    @ObservationIgnored private var refreshing: Task<Void, Never>?

    init(backend: Backend = .current, transport: any Transport = WebTransport(), vault: any SessionVault = KeychainVault(),
         files: CookbookFiles = CookbookFiles(), logs: LogFiles = LogFiles(), photoFolder: URL? = nil,
         healthStore: any HealthStore = AppleHealth(), glanceBox: GlanceBox = .shared) {
        let keeper = SessionKeeper(backend: backend, transport: transport, vault: vault)
        let server = CookbookServer(backend: backend, transport: transport, keeper: keeper)
        (self.keeper, self.server) = (keeper, server)
        let diary = Diary(server: server, files: logs), health = HealthLink(store: healthStore, folder: logs.folder)
        (self.diary, self.health) = (diary, health)
        planner = MealPlanner(server: server, folder: logs.folder)
        glances = GlanceLink(box: glanceBox)
        claude = ClaudeLink(server: server, health: health)
        photos = photoFolder.map { PhotoStore(server: server, transport: transport, folder: $0) } ?? PhotoStore(server: server, transport: transport)
        self.files = files
        glances.kitchen = self
        health.whenRead = { [weak self] in
            self?.glances.write()
            Task { await self?.claude.copyMovement() }
        }
        diary.whenChanged = { [weak self, weak diary, weak health] in
            guard let diary else { return }
            health?.send(diary.log)
            self?.glances.write()
            Task { await WaterReminder.plan(for: diary.log) }
        }
        diary.whenSignedOut = { [weak self] in Task { await self?.refresh() } }
    }

    /// Whose log is open.
    var account: String? { userID }

    func start() async {
        guard phase == .starting else { return }
        if let session = await keeper.session { await open(session) } else { phase = .signedOut }
    }
    func signIn(email: String, password: String) async {
        problem = nil
        do { await open(try await keeper.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)) }
        catch { problem = (error as? ServerError)?.message ?? ServerError.offline.message }
    }
    /// Signing out on purpose removes this account's recipes, photos and log from the phone.
    func signOut() async {
        let account = userID
        _ = await WaterReminder.turn(on: false, log: SavedLog())
        _ = await WeekReminder.turn(on: false, firstWeekday: 1)
        close(saying: nil)
        if let account {
            files.remove(account)
            planner.remove(account)
            await diary.remove(account)
        }
        await photos.removeAll()
        await keeper.signOut()
    }

    private func open(_ session: Session) async {
        userID = session.userID
        email = session.email
        let files = files
        await diary.open(session.userID)
        health.open(session.userID)
        planner.open(session.userID)
        if let copy = await Self.load(files, session.userID) { await show(copy) }
        phase = .open
        glances.takeWaiting()
        glances.write()
        health.send(diary.log)
        Task { await claude.load() }
        async let log: Void = diary.sync()
        await refresh()
        await log
        await planWeek()
    }
    /// Makes this week's set of meals when it is time, from recipes and goals that are up to date.
    func planWeek() async {
        guard phase == .open, hasCookbook, problem == nil else { return }
        await planner.prepareIfNeeded(goals: diary.log.goals.values)
    }
    private func close(saying message: String?) {
        refreshing?.cancel()
        glances.clear()
        diary.close()
        health.close()
        claude.close()
        planner.close()
        (refreshing, userID, saved) = (nil, nil, nil)
        library = RecipeLibrary()
        (email, hasCookbook, isRefreshing, problem) = ("", false, false, message)
        phase = .signedOut
    }

    func refresh() async {
        guard let account = userID else { return }
        if let refreshing { return await refreshing.value }
        isRefreshing = true
        // Not tied to the pull-to-refresh gesture, which is cancelled when its view goes away.
        let task = Task { await update(account) }
        refreshing = task
        await task.value
    }
    /// Saves a recipe's nutrition for everyone at home, then reads the recipe back.
    func save(_ nutrition: Recipe.Nutrition, recipe id: String, updatedAt: String) async throws {
        try await server.save(nutrition, recipe: id, updatedAt: updatedAt)
        await catchUp()
    }
    /// Reads the cookbook after a change made here.
    func catchUp() async {
        // A refresh already on its way may have been answered before the change.
        await refreshing?.value
        await refresh()
    }
    private func update(_ account: String) async {
        let result: Result<SavedCookbook, any Error>
        do { result = .success(try await server.read(since: saved)) } catch { result = .failure(error) }
        // Ignore an answer for an account that has since signed out.
        guard account == userID, !Task.isCancelled else { return }
        switch result {
        case .success(let cookbook):
            if cookbook != saved {
                await show(cookbook)
                guard account == userID else { return }
                try? await Self.store(files, cookbook, account)
                // Signing out while the file was being written must not leave it behind.
                guard account == userID else { return files.remove(account) }
            }
            problem = nil
            refreshes += 1
            let previews = library.recipes.compactMap(\.images.first)
            Task(priority: .utility) { await photos.savePreviews(previews) }
        case .failure(let error):
            if error as? ServerError == .signedOut { return close(saying: ServerError.signedOut.message) }
            problem = (error as? ServerError)?.message ?? ServerError.offline.message
        }
        isRefreshing = false
        refreshing = nil
    }
    private func show(_ cookbook: SavedCookbook) async {
        let account = userID
        let library = await Self.arrange(cookbook)
        guard account == userID else { return }
        saved = cookbook
        self.library = library
        hasCookbook = true
        glances.write()
    }

    // File and sorting work stays off the main thread.
    @concurrent private static func load(_ files: CookbookFiles, _ user: String) async -> SavedCookbook? { files.load(user) }
    @concurrent private static func store(_ files: CookbookFiles, _ cookbook: SavedCookbook, _ user: String) async throws { try files.save(cookbook, user) }
    @concurrent private static func arrange(_ cookbook: SavedCookbook) async -> RecipeLibrary { 
        RecipeLibrary(recipes: cookbook.recipes, batches: cookbook.batches, plan: cookbook.plan, pantry: cookbook.pantry, shopping: cookbook.shopping)
    }
}

import Foundation
import Testing
@testable import CookBook

private struct Offline: Transport { func send(_ request: URLRequest) async throws -> (Data, Int) { throw ServerError.offline } }
private struct SignedIn: SessionVault {
    func load() -> Session? { Session(accessToken: "a", refreshToken: "r", expiresAt: .now.addingTimeInterval(3600), userID: "user", email: "qa@example.test") }
    func save(_ session: Session?) {}
}
private struct NoHealth: HealthStore {
    let isAvailable = false
    func ask(for kinds: [HealthKind]) {}
    func steps(from first: Day) -> [Day: Double] { [:] }
    func workouts(from first: Day) -> [HealthWorkout] { [] }
    func details(of workout: HealthWorkout, splitEvery length: Double) -> WorkoutDetails { WorkoutDetails() }
    func heartRateIsUnasked() -> Bool { false }
    func askForHeartRate() {}
    func weights(from first: Day) -> [HealthWeight] { [] }
    func save(_ entry: LogEntry) {}
    func remove(_ id: UUID) {}
}

@MainActor struct GlanceTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var box: GlanceBox { GlanceBox(folder: folder.appending(path: "phone")) }
    private func kitchen() -> Kitchen {
        Kitchen(backend: Backend(url: URL(string: "http://127.0.0.1:1")!, key: "k"), transport: Offline(), vault: SignedIn(), files: CookbookFiles(folder: folder.appending(path: "c")),
                logs: LogFiles(folder: folder.appending(path: "l")), photoFolder: folder.appending(path: "p"), healthStore: NoHealth(), glanceBox: box)
    }

    @Test func waterFromAWidgetIsCountedOnce() async throws {
        let kitchen = kitchen()
        await kitchen.start()
        #expect(box.current()?.water == 0)
        let added = try #require(box.addWater(240))
        #expect(box.current()?.water == 240)
        kitchen.glances.takeWaiting()
        #expect(box.waiting(for: "user").isEmpty && box.load()?.water == 240 && box.current()?.water == 240)
        // The same message again, as the watch may send it, changes nothing.
        box.add(added)
        #expect(box.current()?.water == 240)
        kitchen.glances.takeWaiting()
        #expect(kitchen.diary.entries(on: .today).count == 1 && box.current()?.water == 240)
    }
    @Test func nobodySignedInMeansNoWater() async {
        #expect(box.addWater(240) == nil)
        let kitchen = kitchen()
        await kitchen.start()
        box.addWater(240)
        await kitchen.signOut()
        #expect(box.load() == nil && box.addWater(240) == nil)
    }
    @Test func anotherPersonsWaterIsLeftAlone() async {
        let kitchen = kitchen()
        await kitchen.start()
        box.add(.water(300, account: "someone else"))
        kitchen.glances.takeWaiting()
        #expect(kitchen.diary.log.entries.isEmpty && box.waiting(for: "someone else").count == 1)
    }
    @Test func theWatchWorksAloneAndCatchesUp() async throws {
        let kitchen = kitchen(), watch = GlanceBox(folder: folder.appending(path: "watch"))
        await kitchen.start()
        watch.receive(try #require(box.load()))
        let first = try #require(watch.addWater(240)), second = try #require(watch.addWater(355))
        #expect(watch.current()?.water == 595)
        guard case .added(let entry) = second.change else { return }
        let undo = Waiting(account: "user", change: .removed(entry.id))
        watch.add(undo)
        #expect(watch.current()?.water == 240)
        // The phone gets all three, in order.
        for one in [first, second, undo] { box.add(one); kitchen.glances.takeWaiting() }
        #expect(kitchen.diary.entries(on: .today).count == 1)
        watch.receive(try #require(box.load()))
        #expect(watch.current()?.water == 240 && !watch.waiting(for: "user").contains { $0.name == first.name })
    }
    @Test func undoingWhatThePhoneAlreadyHasShowsAtOnce() async throws {
        let kitchen = kitchen(), watch = GlanceBox(folder: folder.appending(path: "watch"))
        await kitchen.start()
        watch.receive(try #require(box.load()))
        let added = try #require(watch.addWater(240))
        box.add(added)
        kitchen.glances.takeWaiting()
        watch.receive(try #require(box.load()))
        #expect(watch.waiting(for: "user").isEmpty && watch.current()?.water == 240)
        guard case .added(let entry) = added.change else { return }
        watch.add(Waiting(account: "user", change: .removed(entry.id)))
        #expect(watch.current()?.water == 0)
    }
    @Test func aNewDayStartsEmpty() {
        var goals = Goals()
        goals.waterMilliliters = 1900
        let glance = Glance(account: "user", day: .today, amounts: Amounts([.calories: 900]), goals: goals, water: 700, steps: 5000, exerciseMinutes: 30, dinner: "Soup")
        let next = glance.on(Day.today.adding(1))
        #expect(next.calories == 0 && next.water == 0 && next.steps == nil && next.exerciseMinutes == 0 && next.dinner == nil && next.waterGoal == 1900)
    }
    @Test func widgetLinksLeadSomewhere() {
        for place in [AppPlace.today, .movement, .barcode, .photo, .search, .dinner, .tonight] { #expect(AppPlace(url: place.url) == place) }
        #expect(AppPlace(url: URL(string: "https://example.com/today")!) == nil)
    }
    @Test func tonightComesFromThePlanUntilItIsLogged() async throws {
        let recipe = #"{"id":"r1","title":"Lemon chicken","nutrition":{"calories":600}}"#
        let meal = PlannedMeal(id: "p", date: Day.today.text, slot: "Dinner", kind: "cook", recipeId: "r1", batchId: "", cookServings: 4, eatServings: 2, done: false, note: "")
        var saved = SavedCookbook(householdId: "h", revision: 1, recipes: [try JSONDecoder().decode(Recipe.self, from: Data(recipe.utf8))], batches: [])
        saved.plan = [meal]
        try CookbookFiles(folder: folder.appending(path: "c")).save(saved, "user")
        let kitchen = kitchen()
        await kitchen.start()
        #expect(box.load()?.dinner == "Lemon chicken")
        kitchen.diary.save(.food(LoggedFood(name: "Lemon chicken", meal: .dinner, amounts: Amounts([.calories: 600]), recipeID: "r1", loggedAt: .now)), on: .today)
        #expect(box.load()?.dinner == nil && box.load()?.calories == 600)
    }
}

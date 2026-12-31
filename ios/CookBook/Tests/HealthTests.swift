import Foundation
import HealthKit
import Testing
@testable import CookBook

/// Apple Health as a list of what was asked of it.
private actor PretendHealth: HealthStore {
    nonisolated let isAvailable = true
    private(set) var saved: [UUID: LogEntry] = [:], removals = 0, asked: [HealthKind] = []
    var refuses = false
    func refuse(_ on: Bool) { refuses = on }
    func ask(for kinds: [HealthKind]) { asked += kinds }
    func steps(from first: Day) -> [Day: Double] { [.today: 6480] }
    func workouts(from first: Day) -> [HealthWorkout] { [HealthWorkout(id: UUID(), name: "Run", start: .now, minutes: 32, calories: 300, meters: 5000)] }
    func details(of workout: HealthWorkout, splitEvery length: Double) -> WorkoutDetails { WorkoutDetails() }
    func heartRateIsUnasked() -> Bool { false }
    func askForHeartRate() {}
    func weights(from first: Day) -> [HealthWeight] { [HealthWeight(date: .now, kilograms: 81), HealthWeight(date: Day.today.adding(-1).date, kilograms: 82)] }
    func save(_ entry: LogEntry) throws { if refuses { throw HKError(.errorAuthorizationDenied) }; saved[entry.id] = entry }
    func remove(_ id: UUID) { removals += 1; saved[id] = nil }
}
private struct Offline: Transport { func send(_ request: URLRequest) async throws -> (Data, Int) { throw ServerError.offline } }
private struct SignedIn: SessionVault {
    func load() -> Session? { Session(accessToken: "a", refreshToken: "r", expiresAt: .now.addingTimeInterval(3600), userID: "user", email: "qa@example.test") }
    func save(_ session: Session?) {}
}
private func done(_ revision: Int = 1, more: Bool = false) throws -> LogReply { try LogCoding.decoder().decode(LogReply.self, from: Data(#"{"revision":\#(revision),"more":\#(more),"entries":[]}"#.utf8)) }

@MainActor struct HealthTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let soup = LogEntry.Details.food(LoggedFood(name: "Soup", meal: .lunch, amounts: Amounts([.calories: 200, .iron: 2]), loggedAt: .now))
    private let yoga = LogEntry.Details.exercise(LoggedExercise(name: "Yoga", minutes: 45, calories: 120, effort: .easy, loggedAt: .now))

    @Test func sendsOnlyWhatWasTurnedOnAndFromThatDay() async throws {
        let store = PretendHealth(), health = HealthLink(store: store, folder: folder)
        health.open("user")
        var log = SavedLog()
        let old = LogEntry(day: Day.today.adding(-1), soup), new = LogEntry(day: .today, soup), exercise = LogEntry(day: .today, yoga)
        for entry in [old, new, exercise] { log.save(entry) }
        health.send(log)
        await health.finishSending()
        #expect(await store.saved.isEmpty, "nothing goes out until it is turned on")
        await health.turn(.food, on: true, log: log)
        await health.finishSending()
        #expect(await store.saved.keys.sorted { $0.uuidString < $1.uuidString } == [new.id])
        #expect(await store.asked == [.food])
    }
    @Test func editsAndRemovalsReachAppleHealthOnce() async throws {
        let store = PretendHealth(), health = HealthLink(store: store, folder: folder)
        health.open("user")
        var log = SavedLog(), entry = LogEntry(day: .today, soup)
        log.save(entry)
        await health.turn(.food, on: true, log: log)
        await health.finishSending()
        entry = log.entries[0]
        entry.details = .food(LoggedFood(name: "Stew", meal: .lunch, amounts: Amounts([.calories: 300])))
        log.save(entry)
        health.send(log)
        await health.finishSending()
        #expect(await store.saved[entry.id]?.food?.name == "Stew")
        #expect(await store.removals == 1, "the old version is taken out first")
        health.send(log)
        #expect(health.record.steps(for: log).isEmpty, "nothing is sent twice")

        // Signed out and in again: the log is empty until it has been read.
        health.close()
        health.open("user")
        #expect(health.isOn(.food) && health.record.steps(for: SavedLog()).isEmpty)
        var reading = SavedLog()
        reading.apply(try done(more: true), sent: [], goals: nil)
        #expect(health.record.steps(for: reading).isEmpty)
        log.remove(entry.id)
        log.apply(try done(), sent: log.changes, goals: nil)
        health.send(log)
        await health.finishSending()
        #expect(await store.saved.isEmpty)
    }
    @Test func whatIsRefusedIsTriedAgain() async {
        let store = PretendHealth(), health = HealthLink(store: store, folder: folder)
        health.open("user")
        var log = SavedLog()
        log.save(LogEntry(day: .today, yoga))
        await store.refuse(true)
        await health.turn(.exercise, on: true, log: log)
        await health.finishSending()
        #expect(health.problem != nil && health.record.sent.isEmpty)
        await store.refuse(false)
        health.send(log)
        await health.finishSending()
        #expect(health.problem == nil && health.record.sent.count == 1)
    }
    @Test func movementAddsTheLogAndAppleHealthTogether() async throws {
        let kitchen = Kitchen(backend: Backend(url: URL(string: "http://test.invalid")!, key: "public"), transport: Offline(), vault: SignedIn(), files: CookbookFiles(folder: folder), logs: LogFiles(folder: folder), photoFolder: folder, healthStore: PretendHealth())
        await kitchen.start()
        #expect(kitchen.movement(on: .today).steps == nil)
        for kind in HealthKind.comingIn { await kitchen.health.turn(kind, on: true, log: kitchen.diary.log) }
        kitchen.diary.save(yoga, on: .today)
        kitchen.diary.save(.weight(LoggedWeight(kilograms: 80, loggedAt: .now)), on: .today)
        let movement = kitchen.movement(on: .today)
        #expect(movement.steps == 6480 && movement.minutes == 77 && movement.calories == 420)
        #expect(kitchen.weights.map(\.kilograms) == [82, 80], "a weight added here wins over the scale’s")
        #expect(kitchen.diary.weights.count == 1, "a weight from Apple Health is not saved to the log")
        var goals = Goals()
        goals[.calories] = 2000
        kitchen.diary.save(goals)
        #expect(kitchen.goals(on: .today)[.calories] == 2000)
        goals.countsExercise = true
        kitchen.diary.save(goals)
        #expect(kitchen.goals(on: .today)[.calories] == 2420)
        await kitchen.signOut()
        #expect(kitchen.health.steps.isEmpty && kitchen.health.workouts.isEmpty)
    }
    @Test func everyNutrientHasAPlaceInAppleHealth() {
        #expect(Set(AppleHealth.nutrients.map(\.nutrient)) == Set(Nutrient.allCases).subtracting([.alcohol]))
        for activity in Activity.all where !["Other", "Gardening"].contains(activity.name) { #expect(AppleHealth.type(activity.name) != .other, "\(activity.name)") }
        for activity in Activity.all { #expect(activity.cost.count == 3) }
        for item in AppleHealth.nutrients { #expect(HKQuantityType(item.type).is(compatibleWith: item.unit)) }
    }
    @Test func anEntryAddedLaterKeepsItsDay() {
        let yesterday = Day.today.adding(-1)
        #expect(Day(AppleHealth.time(of: LogEntry(day: yesterday, soup))) == yesterday)
        #expect(Activity.all[0].calories(minutes: 45, effort: .medium, kilograms: 68) == 185)
    }
    @Test func exerciseIsSentTheWayTheServerExpects() throws {
        let entry = LogEntry(day: .today, yoga), data = try LogCoding.encoder().encode(entry)
        let sent = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]), details = try #require(sent["data"] as? [String: Any])
        #expect(sent["kind"] as? String == "exercise" && details["minutes"] as? Double == 45 && details["effort"] as? String == "easy")
        #expect(try LogCoding.decoder().decode(LogEntry.self, from: data).exercise?.name == "Yoga")
    }
    @Test func milkInCoffeeCounts() throws {
        let coffee = try #require(CommonDrink.all.first { $0.takesMilk })
        let black = coffee.logged(240, countsAsWater: true), white = coffee.logged(240, countsAsWater: true, milk: .splash)
        #expect(black.name == "Coffee, black" && white.name == "Coffee with milk" && white.milliliters == 240)
        #expect(abs((white.amounts[.calories] ?? 0) - 17.1) < 0.01 && (white.amounts[.caffeine] ?? 0) < (black.amounts[.caffeine] ?? 0))
        #expect(CommonDrink.water.logged(20, countsAsWater: true, milk: .more).amounts[.calories] == nil)
    }
    @Test func waterNotesStayQuietAfterADrinkOrAMetGoal() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Phoenix"))
        let noon = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12)))
        func hours(_ drink: Date?, _ met: Bool) -> [Int] { WaterReminder.times(now: noon, lastDrink: drink, isGoalMet: met, calendar: calendar).map { calendar.component(.hour, from: $0) } }
        let day = [10, 13, 16, 19]
        #expect(hours(nil, false) == [13, 16, 19] + day + day)
        #expect(hours(noon.addingTimeInterval(-600), false) == [16, 19] + day + day)
        #expect(hours(nil, true) == day + day)
    }
    @Test func aCalorieGoalCanBeARange() {
        var goals = Goals()
        goals[.calories] = 1900
        #expect(goals.calorieText == "1,900" && goals.calorieLeftText(after: 900) == "About 1,000 left")
        goals.caloriesAtMost = 2100
        #expect(goals.calorieText == "1,900 to 2,100" && goals.calorieLeftText(after: 900) == "About 1,000 to 1,200 left")
        #expect(goals.calorieLeftText(after: 2000) == "You’re in your range" && goals.calorieLeftText(after: 2100) == "You’ve reached today’s calories")
    }
}

import Foundation
import Observation

/// Something Apple Health and the log can share. Each is off until the person turns it on.
enum HealthKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case steps, workouts, weightIn, food, drinks, exercise, weightOut
    var id: String { rawValue }
    static let comingIn: [HealthKind] = [.steps, .workouts, .weightIn]
    static let goingOut: [HealthKind] = [.food, .drinks, .exercise, .weightOut]
    /// Everything but sending weight, which stays off unless it is chosen by itself.
    static let usual: [HealthKind] = comingIn + [.food, .drinks, .exercise]

    var name: String {
        switch self {
        case .steps: "Steps"
        case .workouts: "Workouts"
        case .weightIn: "Weight"
        case .food: "Food"
        case .drinks: "Water and drinks"
        case .exercise: "Exercise you add"
        case .weightOut: "Weight you add"
        }
    }
    var detail: String {
        switch self {
        case .steps: "From your iPhone and watch"
        case .workouts: "From your watch and other apps"
        case .weightIn: "From a scale or another app"
        case .food: "Calories, macros, vitamins and minerals"
        case .drinks: "Fluid, caffeine and alcohol"
        case .exercise: "Saved as a workout"
        case .weightOut: "Added to your weight there"
        }
    }
    init(sending kind: LogEntry.Kind) {
        switch kind {
        case .food: self = .food
        case .drink: self = .drinks
        case .exercise: self = .exercise
        case .weight: self = .weightOut
        }
    }
}

/// A workout another app or a watch saved.
struct HealthWorkout: Identifiable, Equatable, Sendable {
    let id: UUID, name: String, start: Date, minutes: Double, calories: Double?, meters: Double?
    var day: Day { Day(start) }
}
struct HealthWeight: Equatable, Sendable { let date: Date, kilograms: Double }

/// Apple Health, or a stand-in for it in tests.
protocol HealthStore: Sendable {
    var isAvailable: Bool { get }
    /// Shows Apple's own question. It never says what was refused for reading.
    func ask(for kinds: [HealthKind]) async throws
    func steps(from first: Day) async throws -> [Day: Double]
    /// What other apps saved. Anything this app saved is left out, so it never counts twice.
    func workouts(from first: Day) async throws -> [HealthWorkout]
    func weights(from first: Day) async throws -> [HealthWeight]
    /// Heart rate and splits, for a workout shared with Claude. `length` is one split in meters.
    func details(of workout: HealthWorkout, splitEvery length: Double) async throws -> WorkoutDetails
    /// True while Apple hasn't asked this person about heart rate yet.
    func heartRateIsUnasked() async -> Bool
    func askForHeartRate() async throws
    func save(_ entry: LogEntry) async throws
    func remove(_ id: UUID) async throws
}

/// The person's choices and what has been sent, kept on this phone for each account.
struct HealthRecord: Codable, Equatable, Sendable {
    /// The day each kind was turned on. Sending starts there, not with the whole history.
    var since: [String: Day] = [:]
    /// Each entry in Apple Health and the version of it that was sent.
    var sent: [UUID: Date] = [:]

    enum Step: Equatable, Sendable { case save(LogEntry), remove(UUID) }
    /// What has to change in Apple Health to match the log.
    func steps(for log: SavedLog) -> [Step] {
        let here = Set(log.entries.map(\.id))
        // A log that is still being read misses entries that weren't removed.
        let gone = log.isComplete ? sent.keys.filter { !here.contains($0) }.map(Step.remove) : []
        return gone + log.entries.filter { entry in
            guard let start = since[HealthKind(sending: entry.details.kind).rawValue] else { return false }
            guard let version = sent[entry.id] else { return entry.day >= start }
            return version != entry.changedAt
        }.map(Step.save)
    }
}

@MainActor @Observable
final class HealthLink {
    private(set) var record = HealthRecord()
    private(set) var steps: [Day: Double] = [:]
    private(set) var workouts: [HealthWorkout] = []
    private(set) var weights: [HealthWeight] = []
    /// Why the last question or save didn't work, if it didn't.
    private(set) var problem: String?
    private(set) var hasLooked = false
    /// True when the last look really read the steps and workouts. A locked phone can't.
    private(set) var isRead = false

    /// Something new was read from Apple Health.
    @ObservationIgnored var whenRead: () -> Void = {}
    @ObservationIgnored private let store: any HealthStore
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var account: String?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var waiting: SavedLog?
    /// How far back Progress looks.
    private static let days = 365

    init(store: any HealthStore, folder: URL) { (self.store, self.folder) = (store, folder) }
    var isAvailable: Bool { store.isAvailable }
    func isOn(_ kind: HealthKind) -> Bool { record.since[kind.rawValue] != nil }

    func open(_ userID: String) {
        account = userID
        record = (try? Data(contentsOf: file(userID))).flatMap { try? LogCoding.decoder().decode(HealthRecord.self, from: $0) } ?? HealthRecord()
        Task { await refresh() }
    }
    /// What was sent is remembered, so signing in again doesn't send it twice.
    func close() {
        sending?.cancel()
        (account, sending, waiting, problem, hasLooked, isRead) = (nil, nil, nil, nil, false, false)
        (record, steps, workouts, weights) = (HealthRecord(), [:], [], [])
    }

    func turn(_ kind: HealthKind, on: Bool, log: SavedLog) async { await turn([kind], on: on, log: log) }
    /// Several at once, so Apple asks only one time.
    func turn(_ kinds: [HealthKind], on: Bool, log: SavedLog) async {
        guard let account else { return }
        if on {
            do { try await store.ask(for: kinds) }
            catch { problem = "Apple Health couldn’t be asked. Please try again."; return }
            guard account == self.account else { return }
        }
        problem = nil
        for kind in kinds { record.since[kind.rawValue] = on ? .today : nil }
        write()
        send(log)
        await refresh()
    }

    // Coming in --------------------------------------------------------------
    func refresh() async {
        guard let account, store.isAvailable else { return }
        let first = Day.today.adding(1 - Self.days)
        async let steps = isOn(.steps) ? store.steps(from: first) : [:]
        async let workouts = isOn(.workouts) ? store.workouts(from: first) : []
        async let weights = isOn(.weightIn) ? store.weights(from: first) : []
        // A locked phone can't be read. What was shown before stays.
        let new = (steps: try? await steps, workouts: try? await workouts, weights: try? await weights)
        guard account == self.account else { return }
        if let steps = new.steps { self.steps = steps }
        if let workouts = new.workouts { self.workouts = workouts }
        if let weights = new.weights { self.weights = weights }
        isRead = new.steps != nil && new.workouts != nil
        hasLooked = true
        whenRead()
    }
    func details(of workout: HealthWorkout, splitEvery length: Double) async throws -> WorkoutDetails { try await store.details(of: workout, splitEvery: length) }
    /// Heart rate is only for Claude, so it is asked for apart from the kinds above.
    func heartRateIsUnasked() async -> Bool {
        guard store.isAvailable, isOn(.workouts) else { return false }
        return await store.heartRateIsUnasked()
    }
    func askForHeartRate() async { try? await store.askForHeartRate() }
    func workouts(on day: Day) -> [HealthWorkout] { workouts.filter { $0.day == day }.sorted { $0.start < $1.start } }

    // Going out --------------------------------------------------------------
    /// Brings Apple Health up to date with the log, one change at a time.
    func send(_ log: SavedLog) {
        guard let account, store.isAvailable, !record.steps(for: log).isEmpty else { return }
        waiting = log
        guard sending == nil else { return }
        sending = Task {
            while account == self.account, !Task.isCancelled, let log = waiting {
                waiting = nil
                await match(log, for: account)
            }
            if account == self.account { sending = nil }
        }
    }
    /// For tests, which wait for everything to be sent.
    func finishSending() async { await sending?.value }

    private func match(_ log: SavedLog, for account: String) async {
        for step in record.steps(for: log) {
            do {
                switch step {
                case .save(let entry):
                    if record.sent[entry.id] != nil { try await store.remove(entry.id) }
                    try await store.save(entry)
                    guard account == self.account else { return }
                    record.sent[entry.id] = entry.changedAt
                case .remove(let id):
                    try await store.remove(id)
                    guard account == self.account else { return }
                    record.sent[id] = nil
                }
                write()
                problem = nil
            } catch {
                // Tried again the next time the app opens or the log changes.
                if account == self.account { problem = "Some entries aren’t in Apple Health yet. Check that HealthyTracking may add them in the Health app." }
            }
        }
    }

    private func file(_ userID: String) -> URL { folder.appending(path: "health-\(userID.filter { $0.isLetter || $0.isNumber || $0 == "-" }).json") }
    private func write() {
        guard let account else { return }
        try? CookbookFiles.prepare(folder)
        try? LogCoding.encoder().encode(record).write(to: file(account), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Exercise to add by hand. Calories follow the usual energy cost of each activity.
struct Activity: Identifiable, Hashable, Sendable {
    let name: String, symbol: String
    /// Metabolic equivalents for easy, medium and hard.
    let cost: [Double]
    var id: String { name }

    func calories(minutes: Double, effort: LoggedExercise.Effort, kilograms: Double) -> Double {
        let met = cost[LoggedExercise.Effort.allCases.firstIndex(of: effort) ?? 1]
        return (met * 3.5 * kilograms / 200 * minutes / 5).rounded() * 5
    }
    static func named(_ name: String) -> Activity? { all.first { $0.name == name } }
    static let common = Array(all.prefix(6))
    static let all: [Activity] = [
        Activity(name: "Strength training", symbol: "dumbbell", cost: [3, 3.5, 6]),
        Activity(name: "Yoga", symbol: "figure.yoga", cost: [2, 2.5, 4]),
        Activity(name: "Swim", symbol: "figure.pool.swim", cost: [5, 6, 9.5]),
        Activity(name: "Cycling", symbol: "figure.outdoor.cycle", cost: [4, 7, 10]),
        Activity(name: "Walk", symbol: "figure.walk", cost: [2.8, 3.5, 4.8]),
        Activity(name: "Hike", symbol: "figure.hiking", cost: [5, 6, 7.5]),
        Activity(name: "Run", symbol: "figure.run", cost: [7, 9.8, 11.5]),
        Activity(name: "Rowing", symbol: "figure.rower", cost: [3.5, 7, 8.5]),
        Activity(name: "Elliptical", symbol: "figure.elliptical", cost: [4.5, 5, 8]),
        Activity(name: "Stairs", symbol: "figure.stairs", cost: [4, 6.8, 8.8]),
        Activity(name: "Interval training", symbol: "figure.highintensity.intervaltraining", cost: [6, 8, 9]),
        Activity(name: "Pilates", symbol: "figure.pilates", cost: [2.5, 3, 4]),
        Activity(name: "Dance", symbol: "figure.dance", cost: [3, 5, 7.5]),
        Activity(name: "Tennis", symbol: "figure.tennis", cost: [5, 7.3, 8]),
        Activity(name: "Basketball", symbol: "figure.basketball", cost: [4.5, 6.5, 8]),
        Activity(name: "Soccer", symbol: "figure.outdoor.soccer", cost: [5, 7, 10]),
        Activity(name: "Skiing", symbol: "figure.skiing.downhill", cost: [4.3, 5.3, 8]),
        Activity(name: "Climbing", symbol: "figure.climbing", cost: [5, 5.8, 8]),
        Activity(name: "Golf", symbol: "figure.golf", cost: [3.5, 4.8, 5.3]),
        Activity(name: "Gardening", symbol: "leaf", cost: [2.5, 3.8, 5]),
        Activity(name: "Other", symbol: "figure.mixed.cardio", cost: [3, 4.5, 7]),
    ]
}

/// A day's movement: what was added here and what Apple Health holds.
struct DayMovement: Equatable {
    var steps: Double?, minutes = 0.0, calories = 0.0
    init(steps: Double?, exercises: [LoggedExercise], workouts: [HealthWorkout]) {
        self.steps = steps
        minutes = exercises.map(\.minutes).reduce(0, +) + workouts.map(\.minutes).reduce(0, +)
        calories = exercises.compactMap(\.calories).reduce(0, +) + workouts.compactMap(\.calories).reduce(0, +)
    }
}
extension Kitchen {
    func movement(on day: Day) -> DayMovement {
        DayMovement(steps: health.steps[day], exercises: diary.entries(on: day).compactMap(\.exercise), workouts: health.workouts(on: day))
    }
    /// The food goal for a day, with that day's exercise added when the person chose to count it.
    func goals(on day: Day) -> Goals {
        var goals = diary.log.goals.values
        if goals.countsExercise, let calories = goals[.calories] {
            let burned = movement(on: day).calories
            goals[.calories] = calories + burned
            goals.caloriesAtMost = goals.caloriesAtMost.map { $0 + burned }
        }
        return goals
    }
    /// One weight per day from the log and Apple Health. One added here wins over a scale's.
    var weights: [DayWeight] {
        var byDay: [Day: HealthWeight] = [:]
        for weight in health.weights where byDay[Day(weight.date)].map({ $0.date <= weight.date }) ?? true { byDay[Day(weight.date)] = weight }
        var all = byDay.mapValues(\.kilograms)
        for weight in diary.weights { all[weight.day] = weight.kilograms }
        return all.map { DayWeight(day: $0, kilograms: $1) }.sorted { $0.day < $1.day }
    }
}

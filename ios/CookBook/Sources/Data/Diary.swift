import Foundation
import Observation

/// The signed-in person's own log. Everything is saved on this phone first, then sent when there is a connection.
@MainActor @Observable
final class Diary {
    private(set) var log = SavedLog()
    /// Why the newest entries are only on this phone, if they are.
    private(set) var problem: String?

    @ObservationIgnored private let server: CookbookServer
    @ObservationIgnored private let files: LogFiles
    @ObservationIgnored private var account: String?
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var isSyncWanted = false
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// The saved sign-in stopped working while the log was being sent.
    @ObservationIgnored var whenSignedOut: () -> Void = {}
    /// The log changed, here or on another device.
    @ObservationIgnored var whenChanged: () -> Void = {}

    init(server: CookbookServer, files: LogFiles = LogFiles()) { (self.server, self.files) = (server, files) }

    func open(_ userID: String) async {
        await writing?.value
        let files = files, saved = await Self.load(files, userID)
        account = userID
        log = saved ?? SavedLog()
        problem = nil
    }
    /// Closes the log and leaves it on this phone for the next sign-in.
    func close() {
        syncing?.cancel()
        retry?.cancel()
        (account, syncing, isSyncWanted, problem) = (nil, nil, false, nil)
        log = SavedLog()
    }
    func remove(_ userID: String) async {
        await writing?.value
        files.remove(userID)
    }

    // Reading ----------------------------------------------------------------
    func entries(on day: Day) -> [LogEntry] { log.entries.filter { $0.day == day }.sorted { $0.loggedAt < $1.loggedAt } }
    /// One weight per day, oldest first. The last one entered on a day counts.
    var weights: [DayWeight] {
        var latest: [Day: LogEntry] = [:]
        for entry in log.entries where entry.weight != nil {
            if let known = latest[entry.day], known.loggedAt > entry.loggedAt { continue }
            latest[entry.day] = entry
        }
        return latest.values.compactMap { entry in entry.weight.map { DayWeight(day: entry.day, kilograms: $0.kilograms) } }.sorted { $0.day < $1.day }
    }
    /// Each day with something logged, oldest first.
    func totals(from first: Day, through last: Day) -> [DayTotals] {
        Dictionary(grouping: log.entries.filter { $0.day >= first && $0.day <= last && $0.weight == nil }, by: \.day)
            .map { DayTotals(day: $0, entries: $1) }.sorted { $0.day < $1.day }
    }
    /// What this person logs, newest first and each food once.
    func recentFoods(limit: Int = 30) -> [LoggedFood] {
        var seen: Set<String> = [], foods: [LoggedFood] = []
        for entry in log.entries.sorted(by: { $0.loggedAt > $1.loggedAt }) {
            guard let food = entry.food, seen.insert(food.foodID ?? food.recipeID ?? food.name.lowercased()).inserted else { continue }
            foods.append(food)
            if foods.count == limit { break }
        }
        return foods
    }

    // Changing ---------------------------------------------------------------
    func save(_ details: LogEntry.Details, on day: Day, replacing old: LogEntry? = nil) {
        change { $0.save(LogEntry(id: old?.id ?? UUID(), day: day, details)) }
    }
    /// Several at once, and what was saved, to take it back.
    @discardableResult func add(_ all: [LogEntry.Details], on day: Day) -> [LogEntry] {
        let entries = all.map { LogEntry(day: day, $0) }
        change { log in for entry in entries { log.save(entry) } }
        return entries
    }
    func remove(_ entries: [LogEntry]) { change { log in for entry in entries { log.remove(entry.id) } } }
    /// Takes in what was added or undone on a widget or the watch.
    func take(_ waiting: [Waiting]) {
        change { log in
            for one in waiting {
                switch one.change {
                case .added(let entry): if !log.entries.contains(where: { $0.id == entry.id }) { log.save(entry, at: entry.changedAt) }
                case .removed(let id): log.remove(id)
                }
            }
        }
    }
    func remove(_ entry: LogEntry) { change { $0.remove(entry.id) } }
    func save(_ goals: Goals) { change { $0.save(goals) } }

    private func change(_ edit: (inout SavedLog) -> Void) {
        guard account != nil else { return }
        edit(&log)
        write()
        whenChanged()
        Task { await sync() }
    }
    private func write() {
        guard let account else { return }
        // One after another, so an older copy never lands on a newer one.
        let log = log, files = files, previous = writing
        writing = Task {
            await previous?.value
            await Self.store(files, log, account)
        }
    }

    // Sending ----------------------------------------------------------------
    func sync() async {
        guard let account else { return }
        isSyncWanted = true
        if let syncing { return await syncing.value }
        let task = Task { await exchange(for: account) }
        syncing = task
        await task.value
    }
    private func exchange(for account: String) async {
        var limit = 200
        retry?.cancel()
        while isSyncWanted, account == self.account, !Task.isCancelled {
            isSyncWanted = false
            let batch = Array(log.changes.prefix(limit)), goals = limit == 1 && !batch.isEmpty ? nil : log.unsentGoals
            do {
                let reply = try await server.syncLog(batch, goals: goals, since: log.revision)
                guard account == self.account, !Task.isCancelled else { return }
                log.apply(reply, sent: batch, goals: goals)
                write()
                whenChanged()
                problem = nil
                if reply.more || log.unsentCount > 0 { isSyncWanted = true }
            } catch {
                guard account == self.account, !Task.isCancelled else { return }
                if error as? ServerError == .invalid, !batch.isEmpty || goals != nil {
                    // One bad change must not hold back the others: find it by sending them one at a time.
                    if batch.count + (goals == nil ? 0 : 1) == 1 { log.giveUp(on: batch.first?.id); write() } else { limit = 1 }
                    isSyncWanted = true
                } else {
                    isSyncWanted = false
                    problem = "Saved on this phone. It’ll be sent when HealthyTracking can be reached."
                    if error as? ServerError == .signedOut { whenSignedOut() } else { tryAgainSoon() }
                }
            }
        }
        if account == self.account { syncing = nil }
    }

    private func tryAgainSoon() {
        guard log.unsentCount > 0 else { return }
        retry = Task {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            // A new task, because sync() cancels this one.
            Task { await sync() }
        }
    }

    // File work stays off the main thread.
    @concurrent private static func load(_ files: LogFiles, _ user: String) async -> SavedLog? { files.load(user) }
    @concurrent private static func store(_ files: LogFiles, _ log: SavedLog, _ user: String) async { try? files.save(log, user) }
}

struct DayWeight: Identifiable, Equatable, Sendable {
    let day: Day, kilograms: Double
    var id: Day { day }
}

struct DayTotals: Identifiable, Sendable {
    let day: Day, entries: [LogEntry]
    let amounts: Amounts, waterMilliliters: Double
    var id: Day { day }
    var exercises: [LoggedExercise] { entries.compactMap(\.exercise) }

    init(day: Day, entries: [LogEntry]) {
        (self.day, self.entries) = (day, entries)
        var amounts = Amounts()
        for entry in entries { amounts.add(entry.amounts) }
        self.amounts = amounts
        waterMilliliters = entries.compactMap(\.drink).filter(\.countsAsWater).reduce(0) { $0 + $1.milliliters }
    }
    /// Entries with calories, and how many of them also list this nutrient.
    func listing(_ nutrient: Nutrient) -> (known: Int, of: Int) {
        let counted = entries.filter { $0.food != nil || $0.amounts[.calories] != nil }
        return (counted.filter { $0.amounts[nutrient] != nil }.count, counted.count)
    }
}

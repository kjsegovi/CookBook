import Foundation
import Observation

/// What this person lets Claude use, and what Claude changed. The choices are kept with the account and checked by the server each time.
@MainActor @Observable
final class ClaudeLink {
    struct Access: Codable, Equatable, Sendable { var health = false, movement = false }
    struct Change: Decodable, Equatable, Identifiable, Sendable {
        enum Area: String, Decodable, Sendable { case home, health }
        let id: UUID, area: Area, summary: String, at: Date, undone: Bool, mine: Bool
    }
    /// One day copied from Apple Health, only while `movement` is on.
    struct Moved: Encodable, Equatable, Sendable {
        /// Claude reads these names as they are, so each says its unit.
        struct Workout: Encodable, Equatable, Sendable {
            struct Split: Encodable, Equatable, Sendable { let seconds: Double, averageHeartRate: Double?, meters: Double? }
            let name: String, start: String, minutes: Double
            var elapsedMinutes: Double?, calories: Double?, distanceMeters: Double?, averageHeartRate: Double?, maxHeartRate: Double?, splitUnit: String?, splits: [Split]?
        }
        let day: Day, steps: Double?, workouts: [Workout]
    }
    /// Nil until it was read once.
    private(set) var access: Access?
    private(set) var changes: [Change] = []
    private(set) var problem: String?
    private(set) var isBusy = false
    /// Workouts are shared, and Apple hasn't asked about heart rate yet.
    private(set) var canAskForHeartRate = false

    @ObservationIgnored private let server: CookbookServer
    @ObservationIgnored private let health: HealthLink
    @ObservationIgnored private var sent: [Moved] = []
    @ObservationIgnored private var isSending = false
    @ObservationIgnored private var startsOver = false
    @ObservationIgnored private var details: [UUID: WorkoutDetails] = [:]
    /// Goes up when the account changes, so a late answer is dropped.
    @ObservationIgnored private var visit = 0
    static let days = 30
    /// The server keeps up to 8,000 bytes of workouts for a day. This leaves room for 20 of them.
    static let splitsPerDay = 75

    init(server: CookbookServer, health: HealthLink) { (self.server, self.health) = (server, health) }

    func close() {
        visit += 1
        (access, changes, problem, isBusy, sent, isSending, startsOver, details, canAskForHeartRate) = (nil, [], nil, false, [], false, false, [:], false)
    }
    func load() async {
        let visit = visit
        do {
            async let access = server.claudeAccess()
            async let changes = server.claudeChanges()
            let new = try await (access, changes)
            guard visit == self.visit else { return }
            // An answer from before a choice was made here must not undo it on screen.
            if !isBusy { self.access = new.0 }
            (self.changes, problem) = (new.1, nil)
            await checkHeartRate(visit)
            await copyMovement()
        } catch { fail(error, visit) }
    }
    func choose(_ new: Access) async {
        guard !isBusy else { return }
        let visit = visit
        isBusy = true
        defer { if visit == self.visit { isBusy = false } }
        do {
            let saved = try await server.save(Access(health: new.health, movement: new.health && new.movement))
            guard visit == self.visit else { return }
            (access, problem, sent) = (saved, nil, [])
            await checkHeartRate(visit)
            if canAskForHeartRate { await askForHeartRate() } else { await copyMovement() }
        } catch { fail(error, visit) }
    }
    private func checkHeartRate(_ visit: Int) async {
        let unasked = access?.movement == true ? await health.heartRateIsUnasked() : false
        if visit == self.visit { canAskForHeartRate = unasked }
    }
    /// Shows Apple's own question, then copies again with whatever was allowed.
    func askForHeartRate() async {
        let visit = visit
        await health.askForHeartRate()
        guard visit == self.visit else { return }
        await checkHeartRate(visit)
        details = [:]
        await copyMovement()
    }
    /// True when it was put back.
    func undo(_ change: Change) async -> Bool {
        let visit = visit
        do {
            try await server.undo(change: change.id)
            guard visit == self.visit else { return false }
            await load()
            return true
        } catch { fail(error, visit); return false }
    }
    private func fail(_ error: any Error, _ visit: Int) {
        guard visit == self.visit, !(error is CancellationError) else { return }
        problem = error as? ServerError == .server(404) ? "This needs a newer version of the HealthyTracking server." : (error as? ServerError)?.message ?? ServerError.offline.message
    }

    /// Copies the last days of steps and workouts, if that is allowed and something is new.
    func copyMovement() async {
        // One at a time. Something new meanwhile, such as heart rate that was just allowed, starts it over.
        guard !isSending else { startsOver = true; return }
        let visit = visit
        isSending = true
        repeat { startsOver = false; await copyOnce(visit) } while startsOver && visit == self.visit
        if visit == self.visit { isSending = false }
    }
    private func copyOnce(_ visit: Int) async {
        guard access?.movement == true, health.isRead else { return }
        let steps = health.steps, workouts = health.workouts, units = Units()
        for workout in workouts where workout.day > Day.today.adding(-Self.days) {
            // The watch can bring the rest of a new workout later, so that one is read again.
            if details[workout.id] != nil, workout.day < Day.today.adding(-1) { continue }
            // A phone that locks meanwhile must not replace a full copy with an empty one.
            guard let read = try? await health.details(of: workout, splitEvery: units.splitLength), visit == self.visit, !startsOver else { return }
            details[workout.id] = read
        }
        let days = Self.movement(steps: steps, workouts: workouts, details: details, units: units)
        guard days != sent else { return }
        // Tried again the next time something is read.
        guard (try? await server.copy(days)) != nil, visit == self.visit, access?.movement == true else { return }
        sent = days
    }
    /// Every day is sent, even an empty one, so turning steps off on the phone clears them there too.
    static func movement(steps: [Day: Double], workouts: [HealthWorkout], details: [UUID: WorkoutDetails] = [:], units: Units = Units(), through last: Day = .today) -> [Moved] {
        let byDay = Dictionary(grouping: workouts, by: \.day)
        return (0..<days).map { back in
            let day = last.adding(-back)
            var room = splitsPerDay
            return Moved(day: day, steps: steps[day].map { $0.rounded() }, workouts: (byDay[day] ?? []).sorted { $0.start < $1.start }.prefix(20).map {
                let more = details[$0.id] ?? WorkoutDetails(), minutes = hundredths($0.minutes), elapsed = more.elapsedMinutes.map(hundredths)
                var workout = Moved.Workout(name: String($0.name.prefix(100)), start: localTime($0.start), minutes: minutes)
                // Only a workout with pauses has two times.
                workout.elapsedMinutes = elapsed.flatMap { $0 - minutes >= 0.1 ? $0 : nil }
                workout.calories = $0.calories?.rounded()
                workout.distanceMeters = $0.meters?.rounded()
                workout.averageHeartRate = more.averageHeartRate?.rounded()
                workout.maxHeartRate = more.maxHeartRate?.rounded()
                if !more.splits.isEmpty, more.splits.count <= room {
                    room -= more.splits.count
                    workout.splitUnit = units.isUS ? "mile" : "kilometer"
                    workout.splits = more.splits.map { .init(seconds: $0.seconds.rounded(), averageHeartRate: $0.averageHeartRate?.rounded(), meters: $0.meters?.rounded()) }
                }
                return workout
            })
        }
    }
}

/// With the phone's own time zone, so a morning run reads as one.
private func localTime(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current)) }
private func hundredths(_ minutes: Double) -> Double { (minutes * 100).rounded() / 100 }

extension CookbookServer {
    private struct Nothing: Encodable {}
    func claudeAccess() async throws -> ClaudeLink.Access { try await call("read_claude_access", Nothing()) }
    func claudeChanges() async throws -> [ClaudeLink.Change] { try await call("list_claude_changes", Nothing()) }
    func save(_ access: ClaudeLink.Access) async throws -> ClaudeLink.Access { try await call("set_claude_access", access) }
    func copy(_ days: [ClaudeLink.Moved]) async throws {
        struct Input: Encodable { let days: [ClaudeLink.Moved] }
        let _: Bool = try await call("save_movement", Input(days: days))
    }
    func undo(change id: UUID) async throws {
        _ = try await post("functions/v1/cookbook/claude/undo", try JSONEncoder().encode(["id": id.uuidString.lowercased()]), explains: true)
    }
    private func call<Answer: Decodable>(_ name: String, _ input: some Encodable) async throws -> Answer {
        let data = try await post("rest/v1/rpc/" + name, try LogCoding.encoder().encode(input))
        guard let answer = try? LogCoding.decoder().decode(Answer.self, from: data) else { throw ServerError.unreadable }
        return answer
    }
}

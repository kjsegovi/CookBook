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
        struct Workout: Encodable, Equatable, Sendable { let name: String, minutes: Double, calories: Double? }
        let day: Day, steps: Double?, workouts: [Workout]
    }
    /// Nil until it was read once.
    private(set) var access: Access?
    private(set) var changes: [Change] = []
    private(set) var problem: String?
    private(set) var isBusy = false

    @ObservationIgnored private let server: CookbookServer
    @ObservationIgnored private let health: HealthLink
    @ObservationIgnored private var sent: [Moved] = []
    @ObservationIgnored private var isSending = false
    /// Goes up when the account changes, so a late answer is dropped.
    @ObservationIgnored private var visit = 0
    static let days = 30

    init(server: CookbookServer, health: HealthLink) { (self.server, self.health) = (server, health) }

    func close() {
        visit += 1
        (access, changes, problem, isBusy, sent, isSending) = (nil, [], nil, false, [], false)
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
            await copyMovement()
        } catch { fail(error, visit) }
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
        guard access?.movement == true, health.isRead, !isSending else { return }
        let visit = visit, days = Self.movement(steps: health.steps, workouts: health.workouts)
        guard days != sent else { return }
        isSending = true
        defer { if visit == self.visit { isSending = false } }
        // Tried again the next time something is read.
        guard (try? await server.copy(days)) != nil, visit == self.visit, access?.movement == true else { return }
        sent = days
    }
    /// Every day is sent, even an empty one, so turning steps off on the phone clears them there too.
    static func movement(steps: [Day: Double], workouts: [HealthWorkout], through last: Day = .today) -> [Moved] {
        let byDay = Dictionary(grouping: workouts, by: \.day)
        return (0..<days).map { back in
            let day = last.adding(-back)
            return Moved(day: day, steps: steps[day].map { $0.rounded() }, workouts: (byDay[day] ?? []).sorted { $0.start < $1.start }.prefix(20).map {
                Moved.Workout(name: String($0.name.prefix(100)), minutes: ($0.minutes * 10).rounded() / 10, calories: $0.calories?.rounded())
            })
        }
    }
}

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

import Foundation
import Testing
@testable import CookBook

/// Answers like the server, and remembers what it was asked.
private actor PretendServer: Transport {
    var access = #"{"health":false,"movement":false}"#, copied: [String] = [], undone: [String] = [], refusesUndo = false
    func refuseUndo() { refusesUndo = true }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        switch request.url!.lastPathComponent {
        case "read_claude_access": return (Data(access.utf8), 200)
        case "set_claude_access": access = body; return (Data(body.utf8), 200)
        case "list_claude_changes":
            return (Data(#"[{"id":"A0000000-0000-4000-8000-000000000001","area":"home","summary":"Added “Rice” to the pantry","at":"2027-01-14T12:00:00.123456+00:00","undone":\#(!undone.isEmpty),"mine":true}]"#.utf8), 200)
        case "save_movement": copied.append(body); return (Data("true".utf8), 200)
        case "undo":
            if refusesUndo { return (Data(#"{"error":"This was changed again since, so it can’t be undone."}"#.utf8), 409) }
            undone.append(body); return (Data(#"{"undone":"x"}"#.utf8), 200)
        default: return (Data(), 500)
        }
    }
}
private struct SignedIn: SessionVault {
    func load() -> Session? { Session(accessToken: "a", refreshToken: "r", expiresAt: .now.addingTimeInterval(3600), userID: "user", email: "qa@example.test") }
    func save(_ session: Session?) {}
}
private struct Walker: HealthStore {
    var isAvailable: Bool { true }
    func ask(for kinds: [HealthKind]) {}
    func steps(from first: Day) -> [Day: Double] { [.today: 6480] }
    func workouts(from first: Day) -> [HealthWorkout] { [HealthWorkout(id: UUID(), name: "Run", start: .now, minutes: 32, calories: 300, meters: 5000)] }
    func weights(from first: Day) -> [HealthWeight] { [] }
    func save(_ entry: LogEntry) {}
    func remove(_ id: UUID) {}
}

@MainActor struct ClaudeTests {
    private let server = PretendServer()
    private func link() async -> ClaudeLink {
        let backend = Backend(url: URL(string: "http://127.0.0.1:1")!, key: "k"), folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let health = HealthLink(store: Walker(), folder: folder)
        health.open("user")
        await health.turn([.steps, .workouts], on: true, log: SavedLog())
        return ClaudeLink(server: CookbookServer(backend: backend, transport: server, keeper: SessionKeeper(backend: backend, transport: server, vault: SignedIn())), health: health)
    }

    @Test func stepsAreCopiedOnlyAfterTheSecondChoice() async {
        let link = await link()
        await link.load()
        #expect(link.access == .init() && link.problem == nil)
        await link.choose(.init(health: true, movement: false))
        #expect(await server.copied.isEmpty)
        await link.choose(.init(health: true, movement: true))
        await link.copyMovement()
        let copied = await server.copied
        #expect(copied.count == 1, "the same days aren't sent again")
        #expect(copied[0].contains("6480") && copied[0].contains("Run"))
        await link.choose(.init(health: false, movement: true))
        #expect(link.access == .init())
        #expect(await server.copied.count == 1)
    }
    @Test func aMonthIsCopiedWithEmptyDays() {
        let days = ClaudeLink.movement(steps: [.today: 10.4], workouts: [])
        #expect(days.count == 30 && days[0].steps == 10 && days[1].steps == nil && days[29].day == Day.today.adding(-29))
    }
    @Test func undoReadsTheListAgainOrSaysWhyNot() async throws {
        let link = await link()
        await link.load()
        let change = try #require(link.changes.first)
        #expect(!change.undone && change.area == .home)
        #expect(await link.undo(change))
        #expect(link.changes.first?.undone == true)
        #expect(await server.undone.first?.contains("a0000000-0000-4000-8000-000000000001") == true)
        await server.refuseUndo()
        #expect(await !link.undo(change))
        #expect(link.problem?.contains("changed again") == true)
        link.close()
        #expect(link.access == nil && link.changes.isEmpty)
    }
}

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
private actor Walker: HealthStore {
    private var isUnasked = true
    private(set) var asked = 0
    nonisolated let isAvailable = true
    func ask(for kinds: [HealthKind]) {}
    func steps(from first: Day) -> [Day: Double] { [.today: 6480] }
    func workouts(from first: Day) -> [HealthWorkout] { [HealthWorkout(id: UUID(), name: "Run", start: .now, minutes: 32, calories: 300, meters: 5000)] }
    func weights(from first: Day) -> [HealthWeight] { [] }
    func details(of workout: HealthWorkout, splitEvery length: Double) -> WorkoutDetails {
        WorkoutDetails(elapsedMinutes: 34, averageHeartRate: isUnasked ? nil : 151.4, maxHeartRate: isUnasked ? nil : 168, splits: [.init(seconds: 600.2, averageHeartRate: isUnasked ? nil : 149, meters: nil)])
    }
    func heartRateIsUnasked() -> Bool { isUnasked }
    func askForHeartRate() { asked += 1; isUnasked = false }
    func save(_ entry: LogEntry) {}
    func remove(_ id: UUID) {}
}

@MainActor struct ClaudeTests {
    private let server = PretendServer(), walker = Walker()
    private func link() async -> ClaudeLink {
        let backend = Backend(url: URL(string: "http://127.0.0.1:1")!, key: "k"), folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let health = HealthLink(store: walker, folder: folder)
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
        #expect(await walker.asked == 1 && !link.canAskForHeartRate, "sharing workouts asks for heart rate, once")
        #expect(copied[0].contains(#""averageHeartRate":151"#) && copied[0].contains(#""elapsedMinutes":34"#) && copied[0].contains(#""distanceMeters":5000"#) && copied[0].contains(#""seconds":600"#))
        await link.choose(.init(health: false, movement: true))
        #expect(link.access == .init())
        #expect(await server.copied.count == 1)
    }
    @Test func aMonthIsCopiedWithEmptyDays() {
        let days = ClaudeLink.movement(steps: [.today: 10.4], workouts: [])
        #expect(days.count == 30 && days[0].steps == 10 && days[1].steps == nil && days[29].day == Day.today.adding(-29))
    }
    @Test func someoneWhoAlreadySharesCanAllowHeartRate() async {
        let link = await link()
        _ = try? await server.send({ var ask = URLRequest(url: URL(string: "http://127.0.0.1/set_claude_access")!); ask.httpBody = Data(#"{"health":true,"movement":true}"#.utf8); return ask }())
        await link.load()
        #expect(await walker.asked == 0 && link.canAskForHeartRate, "opening the screen doesn't bring up Apple's question by itself")
        #expect(await server.copied.last?.contains("averageHeartRate") == false)
        await link.askForHeartRate()
        #expect(!link.canAskForHeartRate)
        #expect(await server.copied.count == 2)
        #expect(await server.copied.last?.contains("averageHeartRate") == true)
    }
    @Test func theFullestDayFitsOnTheServer() throws {
        let start = Day.today.date, runs = (0..<20).map { HealthWorkout(id: UUID(), name: "Interval training", start: start.addingTimeInterval(Double($0) * 60), minutes: 1234.56, calories: 12345, meters: 123456) }
        let split = WorkoutDetails.Split(seconds: 1234, averageHeartRate: 188, meters: nil)
        let long = WorkoutDetails(elapsedMinutes: 1400.25, averageHeartRate: 188, maxHeartRate: 199, splits: Array(repeating: split, count: 40)), short = WorkoutDetails(elapsedMinutes: 1400.25, averageHeartRate: 188, maxHeartRate: 199, splits: Array(repeating: split, count: 35))
        let day = ClaudeLink.movement(steps: [:], workouts: runs, details: Dictionary(uniqueKeysWithValues: runs.enumerated().map { ($1.id, $0 == 1 ? short : long) }), units: Units(Locale(identifier: "de_DE")))[0]
        #expect(day.workouts.count == 20 && day.workouts[0].splits?.count == 40 && day.workouts[1].splits?.count == 35 && day.workouts[2].splits == nil)
        #expect(day.workouts[0].splitUnit == "kilometer")
        // The database counts it with a space after each colon and comma.
        let text = String(decoding: try LogCoding.encoder().encode(day.workouts), as: UTF8.self)
        let spaces = text.filter { $0 == ":" || $0 == "," }.count, size = text.utf8.count + spaces
        #expect(size <= 8000)
        #expect(try Date(day.workouts[0].start, strategy: .iso8601) == start)
        #expect(day.workouts[0].start.contains("T12:00:00"), "the time is this phone's, not Greenwich's")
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

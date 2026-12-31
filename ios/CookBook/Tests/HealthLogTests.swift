import Foundation
import Testing
@testable import CookBook

private let backend = Backend(url: URL(string: "http://test.invalid")!, key: "public")
private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try LogCoding.decoder().decode(type, from: Data(json.utf8)) }
private func json(_ value: some Encodable) throws -> [String: Any] { try #require(try JSONSerialization.jsonObject(with: LogCoding.encoder().encode(value)) as? [String: Any]) }
private func food(_ name: String, _ calories: Double, day: Day = Day(noon)) -> LogEntry {
    LogEntry(day: day, .food(LoggedFood(name: name, meal: .lunch, amounts: Amounts([.calories: calories]), loggedAt: noon)))
}
private let noon = Date(timeIntervalSince1970: 1_800_000_000)
private func reply(_ revision: Int, more: Bool = false, _ rows: String...) throws -> LogReply { try decode(LogReply.self, #"{"revision":\#(revision),"more":\#(more),"entries":[\#(rows.joined(separator: ","))]}"#) }
private func row(_ id: UUID, _ name: String, _ time: String = "2027-01-15T12:00:00.123456+00:00") -> String {
    #"{"id":"\#(id.uuidString.lowercased())","kind":"food","day":"2027-01-15","deleted":false,"changedAt":"\#(time)","data":{"name":"\#(name)","meal":"dinner","amounts":{"calories":100,"somethingNew":3}}}"#
}

struct AmountTests {
    @Test func unknownAmountsStayUnknown() {
        var total = Amounts([.calories: 100, .iron: 2])
        total.add(Amounts([.calories: 50]))
        #expect(total[.calories] == 150 && total[.iron] == 2 && total[.zinc] == nil)
        #expect(total.scaled(by: 2)[.iron] == 4)
        #expect(Amounts([.calories: -5])[.calories] == 0)
        #expect(Amounts([.calories: .infinity])[.calories] == 0)
    }
    @Test func namesFromANewerVersionAreKept() throws {
        let amounts = try decode(Amounts.self, #"{"calories":10,"somethingNew":3}"#).scaled(by: 2)
        #expect(try json(amounts)["somethingNew"] as? Double == 6)
    }
    @Test func changingTheAmountScalesEverything() {
        let egg = LoggedFood(name: "Egg", meal: .breakfast, amounts: Amounts([.calories: 144, .protein: 12]), portion: "1 large", count: 2)
        #expect(egg.portionText == "2 × large")
        #expect(egg.with(count: 3).amounts == Amounts([.calories: 216, .protein: 18]))
        #expect(egg.with(count: 0) == egg)
    }
    @Test func regionsReadTheirOwnUnits() {
        let us = Units(Locale(identifier: "en_US")), france = Units(Locale(identifier: "fr_FR"))
        #expect(us.volumeText(us.milliliters(16)) == "16 oz")
        #expect(abs(us.kilograms(us.weight(80)) - 80) < 0.0001)
        #expect(france.volume(250) == 250 && france.weightName == "kg")
    }
}

struct DayTests {
    @Test func aDayFollowsThePersonNotUTC() throws {
        // 11:30 PM in Phoenix is already the next day in London.
        let late = Date(timeIntervalSince1970: 1_800_081_000)
        #expect(Day(late, timeZone: try #require(TimeZone(identifier: "America/Phoenix"))).text == "2027-01-15")
        #expect(Day(late, timeZone: try #require(TimeZone(identifier: "Europe/London"))).text == "2027-01-16")
    }
    @Test func countsDaysAcrossMonths() throws {
        let day = try decode([Day].self, #"["2028-02-28"]"#)[0]
        #expect(day.adding(1).text == "2028-02-29" && day.adding(2).text == "2028-03-01" && day.adding(-59).text == "2027-12-31")
        #expect(throws: DecodingError.self) { try decode([Day].self, #"["yesterday"]"#) }
    }
    @Test func readsTimesTheWayTheDatabaseWritesThem() throws {
        let time = try #require(LogCoding.date("2027-01-15T08:00:00.123456+00:00"))
        #expect(abs(time.timeIntervalSince(noon) - 0.123456) < 0.001)
        #expect(LogCoding.date("2027-01-15T08:00:00Z") == noon)
        #expect(LogCoding.date(LogCoding.text(noon)) == noon)
        #expect(LogCoding.date("noon") == nil)
    }
}

struct SavedLogTests {
    @Test func sendsWhatTheServerExpects() throws {
        var log = SavedLog()
        let entry = food("Soup", 200)
        log.save(entry, at: noon)
        let sent = try json(try #require(log.changes.first))
        #expect(sent["kind"] as? String == "food" && sent["day"] as? String == entry.day.text && sent["deleted"] == nil)
        #expect((sent["data"] as? [String: Any])?["meal"] as? String == "lunch")
        log.remove(entry.id, at: noon.addingTimeInterval(5))
        let removal = try json(try #require(log.changes.first))
        #expect(log.changes.count == 1 && removal["deleted"] as? Bool == true && removal["data"] == nil && removal["kind"] as? String == "food")
    }
    @Test func anEditMadeWhileSendingIsSentToo() throws {
        var log = SavedLog(), entry = food("Soup", 200)
        log.save(entry, at: noon)
        let sent = log.changes
        entry.details = .food(LoggedFood(name: "Stew", meal: .lunch, amounts: Amounts()))
        log.save(entry, at: noon.addingTimeInterval(1))
        log.apply(try reply(1, row(entry.id, "Soup")), sent: sent, goals: nil)
        #expect(log.entries.first?.food?.name == "Stew" && log.unsentCount == 1)
        log.apply(try reply(2), sent: log.changes, goals: nil)
        #expect(log.unsentCount == 0 && log.revision == 2)
    }
    @Test func takesInOtherDevicesChanges() throws {
        var log = SavedLog()
        let one = UUID(), two = UUID()
        log.apply(try reply(2, row(one, "One"), row(two, "Two"), #"{"id":"x","kind":"mood","deleted":false}"#), sent: [], goals: nil)
        #expect(log.entries.compactMap { $0.food?.name } == ["One", "Two"], "a kind this version doesn’t know is skipped")
        log.apply(try reply(4, #"{"id":"\#(one.uuidString)","kind":"food","day":"2027-01-15","deleted":true,"changedAt":"2027-01-16T00:00:00Z","data":{}}"#, row(two, "Two again")), sent: [], goals: nil)
        #expect(log.entries.compactMap { $0.food?.name } == ["Two again"] && log.unsentCount == 0)
    }
    @Test func aSlowClockCanStillChangeAnEntry() throws {
        var log = SavedLog()
        let id = UUID()
        log.apply(try reply(1, row(id, "Soup", "2027-01-15T12:00:00.5+00:00")), sent: [], goals: nil)
        let old = try #require(log.entries.first)
        log.save(old, at: noon.addingTimeInterval(-86_400))
        #expect(try #require(log.changes.first).changedAt > old.changedAt)
    }
    @Test func goalsAreOptionalAndFollowThePerson() throws {
        var goals = Goals(), log = SavedLog()
        goals[.calories] = 2100
        goals.waterMilliliters = 0
        goals.hidesWeight = true
        #expect(goals.waterMilliliters == nil && goals.hidesWeight)
        log.save(goals, at: noon)
        let sent = log.unsentGoals
        #expect(try json(try #require(sent))["values"] as? [String: Double] == ["calories": 2100, "hidesWeight": 1])
        log.apply(try reply(1), sent: [], goals: sent)
        #expect(log.unsentGoals == nil && log.goals.values == goals)
    }
    @Test func isTheSameAfterReopening() throws {
        let files = LogFiles(folder: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory))
        var log = SavedLog()
        log.save(food("Soup", 200), at: noon)
        log.save(LogEntry(day: Day(noon), .weight(LoggedWeight(kilograms: 80.5, loggedAt: noon))), at: noon)
        try files.save(log, "user")
        #expect(files.load("user") == log)
        #expect(files.load("someone-else") == nil)
        files.remove("user")
        #expect(files.load("user") == nil)
    }
}

/// Answers like the server, one scripted step at a time.
private actor LogServer: Transport {
    private(set) var count = 0
    private let answer: @Sendable (Int, [[String: Any]]) -> (Int, String)
    init(_ answer: @escaping @Sendable (Int, [[String: Any]]) -> (Int, String)) { self.answer = answer }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
        count += 1
        let (status, text) = answer(count, body["changes"] as? [[String: Any]] ?? [])
        if status == 0 { throw ServerError.offline }
        return (Data(text.utf8), status)
    }
}
private struct SignedIn: SessionVault {
    func load() -> Session? { Session(accessToken: "a", refreshToken: "r", expiresAt: .now.addingTimeInterval(3600), userID: "user", email: "qa@example.test") }
    func save(_ session: Session?) {}
}

@MainActor struct DiaryTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private func diary(_ transport: LogServer) async -> Diary {
        let server = CookbookServer(backend: backend, transport: transport, keeper: SessionKeeper(backend: backend, transport: transport, vault: SignedIn()))
        let diary = Diary(server: server, files: LogFiles(folder: folder))
        await diary.open("user")
        return diary
    }
    private func soup(_ name: String = "Soup") -> LogEntry.Details { .food(LoggedFood(name: name, meal: .dinner, amounts: Amounts([.calories: 300]), loggedAt: .now)) }

    @Test func worksOfflineAndCatchesUp() async {
        let transport = LogServer { count, _ in count == 1 ? (0, "") : (200, #"{"revision":1,"more":false,"entries":[]}"#) }
        let diary = await diary(transport)
        diary.save(soup(), on: .today)
        #expect(diary.entries(on: .today).count == 1, "shown before anything is sent")
        await diary.sync()
        #expect(diary.log.unsentCount == 1 && diary.problem != nil)
        await diary.sync()
        #expect(diary.log.unsentCount == 0 && diary.problem == nil)
    }
    @Test func readsEveryPage() async {
        let transport = LogServer { count, _ in (200, #"{"revision":\#(count),"more":\#(count < 3),"entries":[]}"#) }
        let diary = await diary(transport)
        await diary.sync()
        #expect(diary.log.revision == 3)
        #expect(await transport.count == 3)
    }
    @Test func oneRefusedEntryDoesNotHoldBackTheOthers() async {
        let transport = LogServer { _, changes in
            let isBad = changes.contains { (($0["data"] as? [String: Any])?["name"] as? String) == "Bad" }
            return isBad ? (400, #"{"code":"22023"}"#) : (200, #"{"revision":5,"more":false,"entries":[]}"#)
        }
        let diary = await diary(transport)
        for name in ["Good", "Bad", "Fine"] { diary.save(soup(name), on: .today) }
        await diary.sync()
        #expect(diary.log.unsentCount == 0)
        #expect(diary.entries(on: .today).count == 3, "it stays on this phone")
    }
    @Test func passingTroubleKeepsEverythingQueued() async {
        let diary = await diary(LogServer { _, _ in (400, "<html>") })
        for name in ["One", "Two"] { diary.save(soup(name), on: .today) }
        await diary.sync()
        #expect(diary.log.unsentCount == 2 && diary.problem != nil)
    }
    @Test func averagesAYearWithoutHittingTheLimit() {
        let days = (0..<365).map { DayTotals(day: Day.today.adding(-$0), entries: [LogEntry(day: .today, .food(LoggedFood(name: "Day", meal: .dinner, amounts: Amounts([.sodium: 3400]))))]) }
        #expect(UsualDay(days).amounts[.sodium].map { abs($0 - 3400) < 1 } == true)
    }
    @Test func aClosedLogShowsNothingAndOpensAgain() async {
        let transport = LogServer { _, _ in (0, "") }
        let first = await diary(transport)
        first.save(soup(), on: .today)
        await first.sync()
        first.close()
        #expect(first.log.entries.isEmpty)
        first.save(soup(), on: .today)
        #expect(first.log.entries.isEmpty, "nothing is logged while signed out")
        await first.open("user")
        #expect(first.log.entries.count == 1 && first.log.unsentCount == 1)
        await first.open("someone-else")
        #expect(first.log.entries.isEmpty)
    }
    @Test func addsUpTheDay() async {
        let diary = await diary(LogServer { _, _ in (0, "") }), yesterday = Day.today.adding(-1)
        diary.save(soup(), on: .today)
        diary.save(.drink(CommonDrink.water.logged(250, countsAsWater: true)), on: .today)
        diary.save(.drink(CommonDrink.all[5].logged(355, countsAsWater: false)), on: .today)
        diary.save(.weight(LoggedWeight(kilograms: 80, loggedAt: .now.addingTimeInterval(-60))), on: .today)
        diary.save(.weight(LoggedWeight(kilograms: 79, loggedAt: .now)), on: .today)
        diary.save(.weight(LoggedWeight(kilograms: 81, loggedAt: .now)), on: yesterday)
        let totals = diary.totals(from: yesterday, through: .today)
        #expect(totals.count == 1 && totals.first?.waterMilliliters == 250)
        #expect(totals.first?.amounts[.calories]?.rounded() == 449)
        #expect(diary.weights.map(\.kilograms) == [81, 79])
        #expect(WeightTrend.averages(diary.weights).map(\.kilograms) == [81, 80])
        #expect(diary.recentFoods().map(\.name) == ["Soup"])
    }
}

struct FoodTests {
    private let rice = Food(id: "usda:1", name: "Rice", brand: "", source: "usda", basis: .g, per100: Amounts([.calories: 360, .protein: 7]), portions: [.init(label: "1 cup", quantity: 185)])

    @Test func countsPortions() {
        let logged = rice.logged(rice.portions[0], count: 0.5, meal: .dinner)
        #expect(logged.amounts[.calories] == 333)
        #expect(logged.portionText?.replacing(",", with: ".") == "0.5 × cup")
        #expect(rice.choices.map(\.label) == ["1 cup", "100 g", "1 g"])
    }
    @Test func shortBarcodesAreWrittenOut() {
        #expect(Barcode.number("04252614", isShort: true) == "042100005264")
        #expect(Barcode.number("01234531", isShort: true) == "012300000451")
        #expect(Barcode.number("01234541", isShort: true) == "012340000051")
        #expect(Barcode.number("01234565", isShort: true) == "012345000065")
        #expect(Barcode.number("04252614") == "042100005264", "typed in, without knowing which kind it is")
        #expect(Barcode.number("96385074") == "96385074")
        #expect(Barcode.number("042100005264", isShort: true) == "042100005264")
        #expect(Barcode.number("0012345678905") == "0012345678905")
        #expect(Barcode.number("https://example.test") == nil)
    }
    @Test func aRecipeEstimateCountsOnlyWhatItKnows() throws {
        let estimate = try decode(RecipeEstimate.self, #"{"updatedAt":"t","lines":[{"ingredientId":"a","status":"counted","grams":200,"food":{"id":"usda:1","name":"Rice","brand":"","source":"usda","basis":"g","per100":{"calories":360},"portions":[]},"choices":[]},{"ingredientId":"b","status":"noFood","food":null,"grams":null,"choices":[]}]}"#)
        #expect(estimate.countedLines == 1)
        let old = Recipe.Nutrition(servingSize: "1 bowl", text: "From a book")
        let nutrition = estimate.nutrition(servings: 4, keeping: old)
        #expect(nutrition.calories == 180 && nutrition.protein == nil && nutrition.estimated == true)
        #expect(nutrition.servingSize == "1 bowl" && nutrition.text == "From a book")
    }
    @Test func barsAndRingsFillToTheGoalAndNoFurther() {
        #expect(GoalBar.share(1050, of: 2100) == 0.5 && GoalBar.share(3000, of: 2100) == 1)
        #expect(GoalBar.share(100, of: nil) == 0 && GoalBar.share(100, of: 0) == 0)
        #expect(Ring.arcs([0.5, 0.25, 0.5]) == [0...0.5, 0.5...0.75, 0.75...1])
    }
    @Test func macroSharesComeFromTheirEnergy() {
        let shares = Amounts([.calories: 400, .protein: 25, .carbs: 50, .fat: 0]).macroShares
        #expect(abs((shares[.carbs] ?? 0) - 2.0 / 3) < 0.0001 && shares[.fat] == 0)
        #expect(Amounts([.calories: 100]).macroShares.isEmpty)
    }
}

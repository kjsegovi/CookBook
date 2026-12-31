import Foundation
import Testing
@testable import CookBook

private struct Offline: Transport { func send(_ request: URLRequest) async throws -> (Data, Int) { throw ServerError.offline } }
private struct SignedIn: SessionVault {
    func load() -> Session? { Session(accessToken: "a", refreshToken: "r", expiresAt: .now.addingTimeInterval(3600), userID: "user", email: "qa@example.test") }
    func save(_ session: Session?) {}
}
private func food(_ name: String, _ calories: Double, _ meal: Meal = .dinner, id: String? = nil) -> LoggedFood {
    LoggedFood(name: name, meal: meal, amounts: Amounts([.calories: calories]), portion: "1 cup", count: 1, foodID: id, loggedAt: .now)
}

struct DiaryMathTests {
    private let today = Day.today

    @Test func aStreakCountsDaysInARow() {
        let days = Set([0, -1, -2, -4].map { today.adding($0) })
        #expect(Diary.streak(days, today: today) == 3)
        #expect(Diary.streak(days.subtracting([today]), today: today) == 2, "an empty today doesn’t end it")
        #expect(Diary.streak([today.adding(-2)], today: today) == 0 && Diary.streak([], today: today) == 0)
    }
    @Test func goalMinusFoodPlusExerciseIsLeft() {
        var goals = Goals()
        #expect(CalorieSum(goals: goals, food: 500, burned: 300).left == nil)
        goals[.calories] = 2000
        #expect(CalorieSum(goals: goals, food: 500, burned: 300) == CalorieSum(goals: goals, food: 500, burned: 0), "exercise waits until it is switched on")
        #expect(CalorieSum(goals: goals, food: 2100, burned: 0).left == -100)
        goals.countsExercise = true
        #expect(CalorieSum(goals: goals, food: 500, burned: 300).left == 1800)
        goals.caloriesAtMost = 2200
        #expect(CalorieSum(goals: goals, food: 500, burned: 0).left == 1700)
    }
    @Test func foodsEatenTogetherMakeAMeal() {
        func entry(_ name: String, _ day: Int, _ meal: Meal) -> LogEntry { LogEntry(day: today.adding(day), .food(food(name, 100, meal))) }
        let meals = PastMeal.all(in: [entry("Rice", -1, .dinner), entry("Beans", -1, .dinner), entry("Beans", -3, .lunch), entry("Rice", -3, .lunch), entry("Apple", -1, .snack), entry("Eggs", -2, .breakfast), entry("Toast", -2, .breakfast)])
        #expect(meals.map(\.day) == [today.adding(-1), today.adding(-2)], "the same foods show once, and one food alone isn’t a meal")
        #expect(meals[0].amounts[.calories] == 200 && meals[0].meal == .dinner)
    }
    @Test func aWeekStartsWhereTheRegionSays() throws {
        let wednesday = try LogCoding.decoder().decode(Day.self, from: Data(#""2026-12-30""#.utf8))
        #expect(wednesday.week(startingOn: 1).map(\.text).first == "2026-12-27")
        #expect(wednesday.week(startingOn: 2).map(\.text) == ["2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02", "2027-01-03"])
    }
    @Test func weightProgressWorksBothWays() {
        #expect(WeightProgress.share(start: 80, now: 77.5, goal: 75) == 0.5)
        #expect(WeightProgress.share(start: 60, now: 62, goal: 64) == 0.5)
        #expect(WeightProgress.share(start: 80, now: 82, goal: 75) == 0 && WeightProgress.share(start: 80, now: 70, goal: 75) == 1)
    }
    @Test func aDaySplitsByMeal() {
        let totals = DayTotals(day: today, entries: [food("Soup", 300, .lunch), food("Rice", 200), food("Tofu", 250)].map { LogEntry(day: today, .food($0)) }
            + [LogEntry(day: today, .drink(LoggedDrink(name: "Cola", milliliters: 355, countsAsWater: false, amounts: Amounts([.calories: 150]))))])
        #expect(totals.calories(in: .lunch) == 300 && totals.calories(in: .dinner) == 450 && totals.calories(in: .snack) == 0 && totals.drinkCalories == 150)
        #expect(totals.highest(2).map(\.name) == ["Soup", "Tofu"])
    }
    @Test func weekBarsReachTheGoalOrTheHighestDay() {
        #expect(WeekBars.top([1800, 2400], goal: 2000) == 2400 && WeekBars.top([1800], goal: 2000) == 2000 && WeekBars.top([], goal: nil) == 0)
    }
}

@MainActor struct DiaryChangeTests {
    private func diary() async -> Diary {
        let backend = Backend(url: URL(string: "http://test.invalid")!, key: "public"), keeper = SessionKeeper(backend: backend, transport: Offline(), vault: SignedIn())
        let diary = Diary(server: CookbookServer(backend: backend, transport: Offline(), keeper: keeper), files: LogFiles(folder: .temporaryDirectory.appending(path: UUID().uuidString)))
        await diary.open("user")
        return diary
    }
    @Test func copiesAMealAndLeavesTheFirstOne() async {
        let diary = await diary(), yesterday = Day.today.adding(-1)
        for name in ["Rice", "Beans", "Salsa"] { diary.save(.food(food(name, 100, .lunch)), on: yesterday) }
        let copied = diary.copy(diary.foods(.lunch, on: yesterday).compactMap(\.food), to: .dinner, on: .today)
        #expect(diary.foods(.dinner, on: .today).compactMap(\.food?.name) == ["Rice", "Beans", "Salsa"] && diary.foods(.lunch, on: yesterday).count == 3)
        diary.remove(copied)
        #expect(diary.entries(on: .today).isEmpty)
    }
    @Test func movesAFoodToAnotherMeal() async throws {
        let diary = await diary()
        diary.save(.food(food("Soup", 300, .lunch)), on: .today)
        let entry = try #require(diary.foods(.lunch, on: .today).first)
        diary.move(entry, to: .dinner, on: .today)
        #expect(diary.foods(.lunch, on: .today).isEmpty && diary.foods(.dinner, on: .today).map(\.id) == [entry.id])
    }
    @Test func myFoodsAreTheOnesWithoutAListing() async {
        let diary = await diary()
        diary.save(.food(food("Grandma’s stew", 400)), on: .today)
        diary.save(.food(food("Oats", 150, id: "usda:1")), on: .today)
        #expect(diary.myFoods().map(\.name) == ["Grandma’s stew"] && diary.foodCounts["usda:1"] == 1)
    }
}

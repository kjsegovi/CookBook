import Foundation

/// Goal − Food + Exercise = Left.
struct CalorieSum: Equatable, Sendable {
    /// The top of the range, for someone who aims between two numbers.
    let goal: Double?
    let food: Double
    /// Missing unless the person chose to count exercise.
    let exercise: Double?
    init(goals: Goals, food: Double, burned: Double) {
        goal = goals[.calories].map { max($0, goals.caloriesAtMost ?? $0) }
        self.food = food
        exercise = goals.countsExercise ? burned : nil
    }
    var left: Double? { goal.map { $0 + (exercise ?? 0) - food } }
    /// What the bar fills toward.
    var allowed: Double? { goal.map { $0 + (exercise ?? 0) } }
}
extension Kitchen {
    func calorieSum(_ totals: DayTotals) -> CalorieSum {
        CalorieSum(goals: diary.log.goals.values, food: totals.amounts[.calories] ?? 0, burned: movement(on: totals.day).calories)
    }
}

extension Meal {
    /// The heading for a meal. A snack is rarely alone.
    var title: String { self == .snack ? "Snacks" : name }
    var symbol: String {
        switch self {
        case .breakfast: "cup.and.saucer"
        case .lunch: "fork.knife"
        case .dinner: "frying.pan"
        case .snack: "carrot"
        }
    }
}

extension LoggedFood {
    /// The same food, eaten now.
    func now(_ meal: Meal, at date: Date = .now) -> LoggedFood {
        var food = self
        (food.meal, food.loggedAt) = (meal, date)
        return food
    }
    /// The same for every time this food was logged.
    var key: String { foodID ?? recipeID ?? name.lowercased() }
    /// "175 cal, 3 oz, Fage".
    var summary: String { [amounts[.calories].map { "\(Nutrient.calories.text($0)) cal" } ?? "Calories not known", portionText, brand].compactMap(\.self).joined(separator: ", ") }
}

/// Foods eaten together before, to log again in one tap.
struct PastMeal: Identifiable, Equatable, Sendable {
    let day: Day, meal: Meal, foods: [LoggedFood]
    var id: String { "\(day.text) \(meal.rawValue)" }
    var title: String { foods.map(\.name).formatted(.list(type: .and, width: .narrow)) }
    var amounts: Amounts { foods.reduce(into: Amounts()) { $0.add($1.amounts) } }

    /// Meals of two or more foods, newest first. The same foods together show once.
    static func all(in entries: [LogEntry], limit: Int = 30) -> [PastMeal] {
        struct Spot: Hashable { let day: Day, meal: Meal }
        let groups = Dictionary(grouping: entries.filter { $0.food != nil }.sorted { $0.loggedAt < $1.loggedAt }) { Spot(day: $0.day, meal: $0.food?.meal ?? .snack) }
        let order = Meal.allCases
        let meals = groups.filter { $1.count > 1 }.map { PastMeal(day: $0.day, meal: $0.meal, foods: $1.compactMap(\.food)) }
            .sorted { $0.day == $1.day ? order.firstIndex(of: $0.meal)! > order.firstIndex(of: $1.meal)! : $0.day > $1.day }
        var seen: Set<Set<String>> = []
        return Array(meals.filter { seen.insert(Set($0.foods.map(\.key))).inserted }.prefix(limit))
    }
}

extension Diary {
    func foods(_ meal: Meal, on day: Day) -> [LogEntry] { entries(on: day).filter { $0.food?.meal == meal } }
    /// Foods the person typed in or described, newest first and each once.
    func myFoods(limit: Int = 50) -> [LoggedFood] { Array(recentFoods(limit: .max).filter { $0.foodID == nil && $0.recipeID == nil }.prefix(limit)) }
    /// How often each food was logged, by its key.
    var foodCounts: [String: Int] { Dictionary(log.entries.compactMap { $0.food.map { ($0.key, 1) } }, uniquingKeysWith: +) }

    /// Copies foods into a meal and leaves the first ones where they are.
    @discardableResult func copy(_ foods: [LoggedFood], to meal: Meal, on day: Day) -> [LogEntry] {
        let now = Date.now
        // A hair apart, so they keep their order.
        return add(foods.enumerated().map { .food($1.now(meal, at: now.addingTimeInterval(Double($0 - foods.count) / 100))) }, on: day)
    }
    func move(_ entry: LogEntry, to meal: Meal, on day: Day) {
        guard var food = entry.food else { return }
        food.meal = meal
        save(.food(food), on: day, replacing: entry)
    }

    /// Days in a row with food logged. Today doesn't break it while it is still empty.
    var streak: Int { Self.streak(Set(log.entries.filter { $0.food != nil }.map(\.day)), today: .today) }
    nonisolated static func streak(_ days: Set<Day>, today: Day) -> Int {
        var day = days.contains(today) ? today : today.adding(-1), count = 0
        while days.contains(day) { (day, count) = (day.adding(-1), count + 1) }
        return count
    }
}

extension DayTotals {
    func calories(in meal: Meal) -> Double { entries.filter { $0.food?.meal == meal }.compactMap { $0.amounts[.calories] }.reduce(0, +) }
    var drinkCalories: Double { entries.compactMap { $0.drink?.amounts[.calories] }.reduce(0, +) }
    /// The foods with the most calories, highest first.
    func highest(_ count: Int = 5) -> [LoggedFood] {
        Array(entries.compactMap(\.food).filter { ($0.amounts[.calories] ?? 0) > 0 }.sorted { ($0.amounts[.calories] ?? 0) > ($1.amounts[.calories] ?? 0) }.prefix(count))
    }
}

extension Day {
    private var weekday: Int { Calendar(identifier: .gregorian).component(.weekday, from: date) }
    /// The seven days of the week this day is in.
    func week(startingOn first: Int = Calendar.current.firstWeekday) -> [Day] {
        let back = (weekday - first + 7) % 7
        return (0..<7).map { adding($0 - back) }
    }
    /// "W" for Wednesday.
    var letter: String { date.formatted(.dateTime.weekday(.narrow)) }
}

enum WeightProgress {
    /// How far someone has come from their first weight to their goal, from 0 to 1.
    static func share(start: Double, now: Double, goal: Double) -> Double {
        start == goal ? 1 : min(max((start - now) / (start - goal), 0), 1)
    }
}

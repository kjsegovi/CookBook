import Foundation

/// A calendar day as the person lived it, written "2027-01-14". It doesn't move when the phone changes time zone.
struct Day: Hashable, Comparable, Codable, Identifiable, Sendable {
    let text: String
    var id: String { text }

    init(_ date: Date = .now, timeZone: TimeZone = .current) {
        let parts = Self.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        text = String(format: "%04d-%02d-%02d", parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
    }
    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self), parts = text.split(separator: "-").compactMap { Int($0) }
        guard text.count == 10, parts.count == 3 else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a day")) }
        self.text = text
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    static var today: Day { Day() }
    static func < (a: Day, b: Day) -> Bool { a.text < b.text }
    /// Noon on this day, away from clock changes at midnight.
    var date: Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return Self.calendar(.current).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .now
    }
    func adding(_ days: Int) -> Day { Day(Self.calendar(.current).date(byAdding: .day, value: days, to: date) ?? date) }
    var title: String {
        let today = Day.today
        if self == today { return "Today" }
        if self == today.adding(-1) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
    // Always the Gregorian calendar, whatever calendar the phone shows.
    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

enum Meal: String, Codable, CaseIterable, Identifiable, Sendable {
    case breakfast, lunch, dinner, snack
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    /// The likely meal at this time of day.
    static func at(_ date: Date = .now, calendar: Calendar = .current) -> Meal {
        switch calendar.component(.hour, from: date) {
        case 4..<11: .breakfast
        case 11..<15: .lunch
        case 17..<22: .dinner
        default: .snack
        }
    }
}

struct LoggedFood: Codable, Hashable, Sendable {
    var name: String, brand: String? = nil
    var meal: Meal
    var amounts: Amounts
    /// "2 × 1 large", kept so the amount can be changed later. Both are missing when only calories were typed in.
    var portion: String?, count: Double?
    var foodID: String?, recipeID: String?
    var loggedAt: Date?
    /// True when the numbers were worked out from ingredients or a typical value.
    var estimated: Bool?

    var portionText: String? {
        guard let portion, let count else { return nil }
        if count == 1 { return portion }
        let number = count.formatted(.number.precision(.fractionLength(0...2)))
        return portion.hasPrefix("1 ") ? number + " × " + portion.dropFirst(2) : number + " × " + portion
    }
    /// The same food in another amount.
    func with(count new: Double) -> LoggedFood {
        guard let count, count > 0, new > 0 else { return self }
        var food = self
        food.amounts = amounts.scaled(by: new / count)
        food.count = new
        return food
    }
}
struct LoggedDrink: Codable, Equatable, Sendable {
    var name: String, milliliters: Double, countsAsWater: Bool
    var amounts: Amounts
    var loggedAt: Date?
}
struct LoggedWeight: Codable, Equatable, Sendable {
    var kilograms: Double
    var loggedAt: Date?
}

struct LoggedExercise: Codable, Equatable, Sendable {
    enum Effort: String, Codable, CaseIterable, Identifiable, Sendable {
        case easy, medium, hard
        var id: String { rawValue }
        var name: String { rawValue.capitalized }
    }
    var name: String, minutes: Double
    /// Missing when nobody knows.
    var calories: Double?
    var effort: Effort?
    /// When it started.
    var loggedAt: Date?
}

struct LogEntry: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case food, drink, weight, exercise }
    enum Details: Equatable, Sendable {
        case food(LoggedFood), drink(LoggedDrink), weight(LoggedWeight), exercise(LoggedExercise)
        var kind: Kind {
            switch self {
            case .food: .food
            case .drink: .drink
            case .weight: .weight
            case .exercise: .exercise
            }
        }
    }
    var id: UUID, day: Day, changedAt: Date, details: Details

    init(id: UUID = UUID(), day: Day, changedAt: Date = .now, _ details: Details) {
        (self.id, self.day, self.changedAt, self.details) = (id, day, changedAt, details)
    }
    var food: LoggedFood? { if case .food(let food) = details { food } else { nil } }
    var drink: LoggedDrink? { if case .drink(let drink) = details { drink } else { nil } }
    var weight: LoggedWeight? { if case .weight(let weight) = details { weight } else { nil } }
    var exercise: LoggedExercise? { if case .exercise(let exercise) = details { exercise } else { nil } }
    var loggedAt: Date { food?.loggedAt ?? drink?.loggedAt ?? weight?.loggedAt ?? exercise?.loggedAt ?? changedAt }
    var amounts: Amounts { food?.amounts ?? drink?.amounts ?? Amounts() }

    private enum Keys: CodingKey { case id, kind, day, changedAt, data }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        day = try c.decode(Day.self, forKey: .day)
        changedAt = try c.decode(Date.self, forKey: .changedAt)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .food: details = .food(try c.decode(LoggedFood.self, forKey: .data))
        case .drink: details = .drink(try c.decode(LoggedDrink.self, forKey: .data))
        case .weight: details = .weight(try c.decode(LoggedWeight.self, forKey: .data))
        case .exercise: details = .exercise(try c.decode(LoggedExercise.self, forKey: .data))
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id)
        try c.encode(details.kind, forKey: .kind)
        try c.encode(day, forKey: .day)
        try c.encode(changedAt, forKey: .changedAt)
        switch details {
        case .food(let food): try c.encode(food, forKey: .data)
        case .drink(let drink): try c.encode(drink, forKey: .data)
        case .weight(let weight): try c.encode(weight, forKey: .data)
        case .exercise(let exercise): try c.encode(exercise, forKey: .data)
        }
    }
}

/// Every goal is optional. They follow the person to other devices, like the log.
struct Goals: Codable, Equatable, Sendable {
    private var values: [String: Double] = [:]
    init() {}
    init(from decoder: Decoder) throws { values = try decoder.singleValueContainer().decode([String: Double].self) }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }
    private subscript(key: String) -> Double? {
        get { values[key] }
        set { values[key] = newValue.flatMap { $0.isFinite && $0 > 0 ? min($0, 1_000_000) : nil } }
    }
    subscript(nutrient: Nutrient) -> Double? {
        get { self[nutrient.rawValue] }
        set { self[nutrient.rawValue] = newValue }
    }
    /// The top of the range, for someone who'd rather aim between two numbers.
    var caloriesAtMost: Double? { get { self["caloriesAtMost"] } set { self["caloriesAtMost"] = newValue } }
    var calorieText: String? {
        self[.calories].map { goal in Nutrient.calories.text(goal) + (caloriesAtMost.map { $0 > goal ? " to " + Nutrient.calories.text($0) : "" } ?? "") }
    }
    /// What is left of the calorie goal, in a few plain words.
    func calorieLeftText(after eaten: Double) -> String? {
        guard let goal = self[.calories] else { return nil }
        let most = max(caloriesAtMost ?? goal, goal)
        if eaten >= most { return "You’ve reached today’s calories" }
        if eaten >= goal { return "You’re in your range" }
        return "About \(Nutrient.calories.text(goal - eaten))" + (most > goal ? " to \(Nutrient.calories.text(most - eaten))" : "") + " left"
    }
    /// The same, after a planned dinner that isn't logged yet: "About 230 left, with dinner planned".
    func calorieLeftText(after eaten: Double, planned: Double?) -> String? {
        guard let planned, planned > 0, let goal = self[.calories], eaten < goal else { return calorieLeftText(after: eaten) }
        let most = max(caloriesAtMost ?? goal, goal), total = eaten + planned
        if total > most { return (calorieLeftText(after: eaten) ?? "") + ". The planned dinner is a little more" }
        if total >= goal { return "The planned dinner brings you into your range" }
        return (calorieLeftText(after: total) ?? "") + ", with dinner planned"
    }
    var waterMilliliters: Double? { get { self["water"] } set { self["water"] = newValue } }
    var weightKilograms: Double? { get { self["weight"] } set { self["weight"] = newValue } }
    var steps: Double? { get { self["steps"] } set { self["steps"] = newValue } }
    /// Off unless chosen: a workout doesn't change the food goal by itself.
    var countsExercise: Bool { get { self["countsExercise"] != nil } set { self["countsExercise"] = newValue ? 1 : nil } }
    var hidesWeight: Bool { get { self["hidesWeight"] != nil } set { self["hidesWeight"] = newValue ? 1 : nil } }
}

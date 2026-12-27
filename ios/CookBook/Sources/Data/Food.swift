import Foundation

/// A food from USDA FoodData Central or Open Food Facts. Amounts are for 100 g, or 100 ml for drinks sold by volume.
struct Food: Codable, Equatable, Hashable, Identifiable, Sendable {
    enum Basis: String, Codable, Sendable { case g, ml }
    struct Portion: Codable, Equatable, Hashable, Sendable { var label: String, quantity: Double }
    var id: String, name: String, brand: String, source: String
    var basis: Basis
    var per100: Amounts
    var portions: [Portion]

    static func == (a: Food, b: Food) -> Bool { a.id == b.id && a.per100 == b.per100 && a.portions == b.portions }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var isFromVolunteers: Bool { source == "openfoodfacts" }
    /// The food's own measures, then plain grams or milliliters.
    var choices: [Portion] {
        let hundred = Portion(label: "100 \(basis.rawValue)", quantity: 100), one = Portion(label: "1 \(basis.rawValue)", quantity: 1)
        return portions + [hundred, one].filter { !portions.contains($0) }
    }
    func amounts(_ quantity: Double) -> Amounts { per100.scaled(by: quantity / 100) }

    func logged(_ portion: Portion, count: Double, meal: Meal, at date: Date = .now) -> LoggedFood {
        LoggedFood(name: name, brand: brand.isEmpty ? nil : brand, meal: meal, amounts: amounts(portion.quantity * count), portion: portion.label, count: count, foodID: id, loggedAt: date)
    }
}

/// A first guess at what each ingredient weighs and holds, for the person to check.
struct RecipeEstimate: Decodable, Equatable, Sendable {
    struct Line: Decodable, Equatable, Identifiable, Sendable {
        enum Status: String, Decodable, Sendable { case counted, noAmount, noFood, unclearAmount }
        var ingredientId: String, status: Status, food: Food?, grams: Double?, choices: [Food]
        var id: String { ingredientId }
        var amounts: Amounts? { if let food, let grams { food.amounts(grams) } else { nil } }
    }
    var updatedAt: String, lines: [Line]

    var countedLines: Int { lines.filter { $0.amounts != nil }.count }
    func perServing(_ servings: Double) -> Amounts {
        var total = Amounts()
        for amounts in lines.compactMap(\.amounts) { total.add(amounts) }
        return total.scaled(by: 1 / max(servings, 0.000001))
    }
    /// What gets saved to the recipe. Its own serving size and nutrition notes stay as they were.
    func nutrition(servings: Double, keeping old: Recipe.Nutrition?) -> Recipe.Nutrition {
        let amounts = perServing(servings)
        func rounded(_ nutrient: Nutrient) -> Double? { amounts[nutrient].map { nutrient == .calories || nutrient == .sodium ? $0.rounded() : ($0 * 10).rounded() / 10 } }
        return Recipe.Nutrition(calories: rounded(.calories), protein: rounded(.protein), carbs: rounded(.carbs), fat: rounded(.fat), fiber: rounded(.fiber),
                                sugar: rounded(.sugar), sodium: rounded(.sodium), servingSize: old?.servingSize, text: old?.text, estimated: true)
    }
}

extension Recipe.Nutrition {
    var amounts: Amounts {
        let known: [(Nutrient, Double?)] = [(.calories, calories), (.protein, protein), (.carbs, carbs), (.fat, fat), (.fiber, fiber), (.sugar, sugar), (.sodium, sodium)]
        var amounts = Amounts()
        for (nutrient, value) in known { amounts[nutrient] = value }
        return amounts
    }
}
extension Recipe {
    func logged(servings: Double, meal: Meal, at date: Date = .now) -> LoggedFood {
        LoggedFood(name: String(title.prefix(200)), meal: meal, amounts: (nutrition?.amounts ?? Amounts()).scaled(by: servings), portion: "1 serving", count: servings, recipeID: id, loggedAt: date, estimated: nutrition?.estimated)
    }
}

enum Barcode {
    /// Whether the last digit matches the others, as on every full barcode.
    static func addsUp(_ digits: String) -> Bool {
        let numbers = digits.compactMap(\.wholeNumberValue).reversed()
        let sum = numbers.enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 1 : 3) }
        return sum.isMultiple(of: 10)
    }
    /// The number to look up. Small packages carry a shortened code (UPC-E), written out in full here.
    static func number(_ payload: String, isShort: Bool = false) -> String? {
        let digits = payload.filter { $0.isASCII && $0.isNumber }
        guard [8, 12, 13, 14].contains(digits.count) else { return nil }
        // Typed in, both kinds have eight digits. Only a full one (EAN-8) adds up by itself.
        guard digits.count == 8, isShort || !addsUp(digits) else { return digits }
        let d = digits.map { String($0) }, middle: [String]
        switch d[6] {
        case "0", "1", "2": middle = [d[1], d[2], d[6], "0000", d[3], d[4], d[5]]
        case "3": middle = [d[1], d[2], d[3], "00000", d[4], d[5]]
        case "4": middle = [d[1], d[2], d[3], d[4], "00000", d[5]]
        default: middle = [d[1], d[2], d[3], d[4], d[5], "0000", d[6]]
        }
        return d[0] + middle.joined() + d[7]
    }
}

/// Drinks to log without searching. The numbers are typical ones for 100 ml.
struct CommonDrink: Identifiable, Hashable, Sendable {
    enum Milk: String, CaseIterable, Identifiable, Sendable {
        case none = "None", splash = "A splash", more = "More"
        var id: String { rawValue }
        /// How much of the cup is milk.
        fileprivate var milliliters: Double { switch self { case .none: 0; case .splash: 30; case .more: 90 } }
    }
    let name: String, symbol: String, milliliters: Double, countsAsWater: Bool
    fileprivate let per100: [Nutrient: Double]
    var takesMilk = false
    var id: String { name }
    /// The amount is the whole cup, with the milk in it.
    func logged(_ milliliters: Double, countsAsWater: Bool, milk: Milk = .none, at date: Date = .now) -> LoggedDrink {
        let poured = takesMilk ? min(milk.milliliters, milliliters) : 0
        var amounts = Amounts(per100).scaled(by: (milliliters - poured) / 100)
        if poured > 0 { amounts.add(Amounts(Self.milk).scaled(by: poured / 100)) }
        return LoggedDrink(name: poured > 0 ? name.prefix { $0 != "," } + " with milk" : name, milliliters: milliliters, countsAsWater: countsAsWater, amounts: amounts, loggedAt: date)
    }
    private static let milk: [Nutrient: Double] = [.calories: 50, .protein: 3.4, .carbs: 4.9, .fat: 1.9, .sugar: 4.9]
    static let water = CommonDrink(name: "Water", symbol: "waterbottle", milliliters: 250, countsAsWater: true, per100: [:])
    static let all: [CommonDrink] = [
        water,
        CommonDrink(name: "Coffee, black", symbol: "cup.and.saucer", milliliters: 240, countsAsWater: true, per100: [.calories: 1, .caffeine: 40], takesMilk: true),
        CommonDrink(name: "Tea, no sugar", symbol: "mug", milliliters: 240, countsAsWater: true, per100: [.calories: 1, .caffeine: 20], takesMilk: true),
        CommonDrink(name: "Milk, 2%", symbol: "drop", milliliters: 240, countsAsWater: true, per100: milk),
        CommonDrink(name: "Orange juice", symbol: "takeoutbag.and.cup.and.straw", milliliters: 240, countsAsWater: false, per100: [.calories: 46, .protein: 0.7, .carbs: 10.6, .fat: 0.2, .sugar: 8.6]),
        CommonDrink(name: "Cola", symbol: "bubbles.and.sparkles", milliliters: 355, countsAsWater: false, per100: [.calories: 42, .carbs: 10.6, .sugar: 10.6, .caffeine: 9]),
        CommonDrink(name: "Beer", symbol: "wineglass", milliliters: 355, countsAsWater: false, per100: [.calories: 43, .protein: 0.5, .carbs: 3.6, .alcohol: 3.9]),
        CommonDrink(name: "Wine", symbol: "wineglass", milliliters: 150, countsAsWater: false, per100: [.calories: 84, .protein: 0.1, .carbs: 2.7, .alcohol: 9.5]),
    ]
}

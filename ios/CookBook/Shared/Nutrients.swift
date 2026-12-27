import Foundation

/// What the log can add up. The raw values are the names used on the server.
enum Nutrient: String, CaseIterable, Identifiable, Sendable {
    case calories, protein, carbs, fat, fiber, sugar, saturatedFat, monounsaturatedFat, polyunsaturatedFat, cholesterol, sodium
    case potassium, calcium, iron, magnesium, phosphorus, zinc, copper, manganese, selenium
    case vitaminA, vitaminC, vitaminD, vitaminE, vitaminK, thiamin, riboflavin, niacin, vitaminB6, folate, vitaminB12, caffeine, alcohol

    var id: String { rawValue }
    static let macros: [Nutrient] = [.protein, .carbs, .fat]
    static let label: [Nutrient] = [.saturatedFat, .monounsaturatedFat, .polyunsaturatedFat, .cholesterol, .sodium, .fiber, .sugar, .caffeine, .alcohol]
    static let vitaminsAndMinerals: [Nutrient] = [
        .vitaminA, .vitaminC, .vitaminD, .vitaminE, .vitaminK, .thiamin, .riboflavin, .niacin, .vitaminB6, .folate, .vitaminB12,
        .potassium, .calcium, .iron, .magnesium, .phosphorus, .zinc, .copper, .manganese, .selenium,
    ]

    var name: String {
        switch self {
        case .calories: "Calories"
        case .protein: "Protein"
        case .carbs: "Carbs"
        case .fat: "Fat"
        case .fiber: "Fiber"
        case .sugar: "Sugar"
        case .saturatedFat: "Saturated fat"
        case .monounsaturatedFat: "Monounsaturated fat"
        case .polyunsaturatedFat: "Polyunsaturated fat"
        case .cholesterol: "Cholesterol"
        case .sodium: "Sodium"
        case .potassium: "Potassium"
        case .calcium: "Calcium"
        case .iron: "Iron"
        case .magnesium: "Magnesium"
        case .phosphorus: "Phosphorus"
        case .zinc: "Zinc"
        case .copper: "Copper"
        case .manganese: "Manganese"
        case .selenium: "Selenium"
        case .vitaminA: "Vitamin A"
        case .vitaminC: "Vitamin C"
        case .vitaminD: "Vitamin D"
        case .vitaminE: "Vitamin E"
        case .vitaminK: "Vitamin K"
        case .thiamin: "Thiamin"
        case .riboflavin: "Riboflavin"
        case .niacin: "Niacin"
        case .vitaminB6: "Vitamin B6"
        case .folate: "Folate"
        case .vitaminB12: "Vitamin B12"
        case .caffeine: "Caffeine"
        case .alcohol: "Alcohol"
        }
    }
    var unit: String {
        switch self {
        case .calories: ""
        case .protein, .carbs, .fat, .fiber, .sugar, .saturatedFat, .monounsaturatedFat, .polyunsaturatedFat, .alcohol: "g"
        case .selenium, .vitaminA, .vitaminD, .vitaminK, .folate, .vitaminB12: "mcg"
        default: "mg"
        }
    }
    /// The amount US food labels call 100% for one day, for adults and children from 4 years.
    var dailyValue: Double? {
        switch self {
        case .vitaminA: 900
        case .vitaminC: 90
        case .vitaminD: 20
        case .vitaminE: 15
        case .vitaminK: 120
        case .thiamin: 1.2
        case .riboflavin: 1.3
        case .niacin: 16
        case .vitaminB6: 1.7
        case .folate: 400
        case .vitaminB12: 2.4
        case .potassium: 4700
        case .calcium: 1300
        case .iron: 18
        case .magnesium: 420
        case .phosphorus: 1250
        case .zinc: 11
        case .copper: 0.9
        case .manganese: 2.3
        case .selenium: 55
        default: nil
        }
    }
    func text(_ amount: Double) -> String {
        let digits = self == .calories || amount >= 10 ? 0 : 1
        let number = amount.formatted(.number.precision(.fractionLength(0...digits)))
        return unit.isEmpty ? number : number + " " + unit
    }
}

/// Amounts by nutrient. An unknown amount is missing, never zero.
/// Names this version doesn't know are kept, so an older app can't erase what a newer one saved.
struct Amounts: Codable, Hashable, Sendable {
    private var values: [String: Double]
    init(_ values: [Nutrient: Double] = [:]) {
        self.values = [:]
        for (nutrient, amount) in values { self[nutrient] = amount }
    }
    init(from decoder: Decoder) throws { values = try decoder.singleValueContainer().decode([String: Double].self) }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }

    subscript(nutrient: Nutrient) -> Double? {
        get { values[nutrient.rawValue] }
        set { values[nutrient.rawValue] = newValue.map(Self.allowed) }
    }
    var isEmpty: Bool { values.isEmpty }

    func scaled(by factor: Double) -> Amounts {
        var scaled = self
        scaled.values = values.mapValues { Self.allowed($0 * factor) }
        return scaled
    }
    mutating func add(_ other: Amounts) { values.merge(other.values) { Self.allowed($0 + $1) } }

    /// The server accepts zero to a million, to three decimals here.
    private static func allowed(_ amount: Double) -> Double {
        guard amount.isFinite else { return 0 }
        return (min(max(amount, 0), 1_000_000) * 1000).rounded() / 1000
    }
}

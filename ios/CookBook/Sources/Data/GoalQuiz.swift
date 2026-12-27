import Foundation

/// A few answers that turn into daily goals. The answers stay on this phone; only the goals are saved to the account.
struct GoalQuiz: Codable, Equatable, Sendable {
    enum Aim: String, Codable, CaseIterable, Identifiable, Sendable {
        case lose, keep, gain
        var id: Self { self }
        var name: String { switch self { case .lose: "Lose weight"; case .keep: "Stay about the same"; case .gain: "Gain weight" } }
    }
    /// The formulas and the vitamin tables were made for women and men.
    enum Formula: String, Codable, CaseIterable, Identifiable, Sendable {
        case female, male, between
        var id: Self { self }
        var name: String { switch self { case .female: "Female"; case .male: "Male"; case .between: "In between" } }
    }
    enum Activity: String, Codable, CaseIterable, Identifiable, Sendable {
        case sitting, light, active, veryActive
        var id: Self { self }
        var name: String { switch self { case .sitting: "Mostly sitting"; case .light: "Lightly active"; case .active: "Active"; case .veryActive: "Very active" } }
        var detail: String {
            switch self {
            case .sitting: "A desk job, little exercise"
            case .light: "On your feet some of the day, or exercise 1 to 3 days a week"
            case .active: "Exercise 3 to 5 days a week"
            case .veryActive: "Hard exercise most days, or physical work"
            }
        }
        var factor: Double { switch self { case .sitting: 1.2; case .light: 1.375; case .active: 1.55; case .veryActive: 1.725 } }
    }
    enum Pace: String, Codable, CaseIterable, Identifiable, Sendable {
        case slow, steady, fast
        var id: Self { self }
        var name: String { switch self { case .slow: "Slow"; case .steady: "Steady"; case .fast: "Faster" } }
        /// Kilograms a week.
        func kilograms(_ aim: Aim) -> Double {
            switch (aim, self) {
            case (.keep, _): 0
            case (.lose, .slow): 0.25
            case (.lose, .steady): 0.45
            case (.lose, .fast): 0.7
            case (.gain, .slow): 0.1
            case (.gain, .steady): 0.2
            case (.gain, .fast): 0.35
            }
        }
    }

    var aim = Aim.keep, formula = Formula.between, activity = Activity.light, pace = Pace.steady
    var age: Double?, centimeters: Double?, kilograms: Double?, goalKilograms: Double?
    var isPregnantOrNursing = false

    var isComplete: Bool {
        guard let age, let centimeters, let kilograms else { return false }
        return (13...110).contains(age) && (100...250).contains(centimeters) && (30...350).contains(kilograms)
    }

    struct Result: Equatable, Sendable {
        /// Missing when a phone shouldn't be the one to work this out.
        var goals: Goals?
        /// What the person should know about these numbers, in plain words.
        var notes: [String] = []
    }

    /// Daily goals from the answers. A water goal, steps and other goals the person already has are kept.
    func result(keeping old: Goals = Goals()) -> Result {
        guard isComplete, let age, let centimeters, let kilograms else { return Result(goals: nil) }
        if age < 18 { return Result(goals: nil, notes: ["Under 18, bodies are still growing, so these formulas don’t fit. A doctor or dietitian can help with numbers. You can still plan meals here."]) }
        if isPregnantOrNursing { return Result(goals: nil, notes: ["What you need changes while you’re pregnant or breastfeeding, so please get your numbers from your doctor or midwife. You can still plan meals here."]) }
        var notes: [String] = []
        let meters = centimeters / 100, healthyLow = 18.5 * meters * meters
        var aim = aim, goalWeight = aim == .keep ? nil : goalKilograms
        if aim == .lose, kilograms < healthyLow {
            (aim, goalWeight) = (.keep, nil)
            notes.append("Your weight is already below the usual healthy range for your height, so this goal keeps it steady. Please talk to a doctor before losing weight.")
        } else if aim == .lose, let goal = goalWeight, goal < healthyLow {
            (aim, goalWeight) = (.keep, nil)
            notes.append("That goal weight is below the usual healthy range for your height, so this goal keeps your weight steady instead.")
        } else if let goal = goalWeight, (goal - kilograms) * (aim == .lose ? -1 : 1) <= 0 {
            goalWeight = nil
            notes.append("Your goal weight doesn’t match what you want to do, so it was left out.")
        }

        // Mifflin-St Jeor: energy at rest, then what a day like yours adds.
        let offset: Double = switch formula { case .female: -161; case .male: 5; case .between: -78 }
        let needed = (10 * kilograms + 6.25 * centimeters - 5 * age + offset) * activity.factor
        let change = pace.kilograms(aim) * 7700 / 7
        let lowest: Double = formula == .female ? 1200 : 1500
        var calories = needed
        switch aim {
        case .keep: break
        case .gain: calories = needed + change
        case .lose:
            calories = max(needed - change, min(lowest, needed))
            if needed <= lowest { notes.append("Eating less than you need now would be very little food, so this goal keeps your weight steady. More movement can help.") }
            else if needed - change < lowest { notes.append("This stops at \(Nutrient.calories.text(lowest)) calories, because less makes it hard to get what your body needs. It may go slower than you chose.") }
        }
        calories = (calories / 10).rounded() * 10

        var goals = old
        goals[.calories] = calories
        goals.caloriesAtMost = nil
        // Protein follows a weight in the healthy range, so it doesn't run away for a heavier body.
        let protein = min(min(kilograms, 25 * meters * meters) * (aim == .keep ? 1.2 : 1.6), calories * 0.35 / 4)
        let fat = calories * 0.3 / 9
        goals[.protein] = protein.rounded()
        goals[.fat] = fat.rounded()
        goals[.carbs] = ((calories - protein * 4 - fat * 9) / 4).rounded()
        goals[.fiber] = (calories * 14 / 1000).rounded()
        goals[.saturatedFat] = (calories * 0.1 / 9).rounded(.down)
        goals[.sodium] = 2300
        for (nutrient, amount) in Self.vitaminsAndMinerals(age: age, formula) { goals[nutrient] = amount }
        if old.waterMilliliters == nil { goals.waterMilliliters = drinks }
        if let goalWeight { goals.weightKilograms = goalWeight } else if old.weightKilograms != nil { goals.weightKilograms = nil }
        return Result(goals: goals, notes: notes)
    }

    /// About 9 cups a day for women and 13 for men: what comes from drinks in the water amounts
    /// of the National Academies. The rest of a day's water is in food.
    var drinks: Double {
        let cups: Double = switch formula { case .female: 9; case .male: 13; case .between: 11 }
        return cups * 236.588
    }

    /// Recommended daily amounts for adults, from the Dietary Reference Intakes shared by the US and Canada.
    static func vitaminsAndMinerals(age: Double, _ formula: Formula) -> [Nutrient: Double] {
        // Someone in between gets the higher of the two, which is well within what is safe.
        func pick(_ female: Double, _ male: Double) -> Double { switch formula { case .female: female; case .male: male; case .between: max(female, male) } }
        return [
            .vitaminA: pick(700, 900), .vitaminC: pick(75, 90), .vitaminD: age > 70 ? 20 : 15, .vitaminE: 15, .vitaminK: pick(90, 120),
            .thiamin: pick(1.1, 1.2), .riboflavin: pick(1.1, 1.3), .niacin: pick(14, 16), .vitaminB6: age > 50 ? pick(1.5, 1.7) : 1.3,
            .folate: 400, .vitaminB12: 2.4, .potassium: pick(2600, 3400),
            .calcium: age > 70 ? 1200 : age > 50 ? pick(1200, 1000) : 1000, .iron: age > 50 ? 8 : pick(18, 8),
            .magnesium: age > 30 ? pick(320, 420) : pick(310, 400), .phosphorus: 700, .zinc: pick(8, 11), .copper: 0.9, .manganese: pick(1.8, 2.3), .selenium: 55,
        ]
    }
}

extension Nutrient {
    /// Something to stay under, where everything else is something to reach.
    var isLimit: Bool { self == .saturatedFat || self == .sodium }
}

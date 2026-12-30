import SwiftUI

/// A sheet with a title, a way out, and one form.
struct LogSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form { content }
                .scrollContentBackground(.hidden)
                .background(.paper)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
    }
}

struct DrinkSheet: View {
    let day: Day
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var drink = CommonDrink.water
    @State private var amount: Double? = Units().volume(CommonDrink.water.milliliters).rounded()
    @State private var countsAsWater = true
    @State private var milk = CommonDrink.Milk.none
    private let units = Units()

    private var milliliters: Double { units.milliliters(amount ?? 0) }
    var body: some View {
        LogSheet(title: "Add a drink") {
            Section {
                Picker("Drink", selection: $drink) { ForEach(CommonDrink.all) { Label($0.name, systemImage: $0.symbol).tag($0) } }
                NumberField("Amount", value: $amount, unit: units.volumeName)
                if drink.takesMilk { Picker("Milk", selection: $milk) { ForEach(CommonDrink.Milk.allCases) { Text($0.rawValue).tag($0) } } }
                Toggle("Count toward water", isOn: $countsAsWater)
                LabeledContent("Calories", value: Nutrient.calories.text(logged.amounts[.calories] ?? 0))
            } footer: { Text("Calories here are typical ones. For a bottle or can, search its name or scan its barcode instead.") }
            Button("Add drink") {
                kitchen.diary.save(.drink(logged), on: day)
                dismiss()
            }
            .wideAction()
            .disabled(milliliters <= 0 || milliliters > 20_000)
        }
        .onChange(of: drink) { _, new in
            amount = units.volume(new.milliliters).rounded()
            countsAsWater = new.countsAsWater
            milk = .none
        }
    }
    private var logged: LoggedDrink { drink.logged(milliliters, countsAsWater: countsAsWater, milk: milk) }
}

struct WeightSheet: View {
    @State var day: Day
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double?
    private let units = Units()

    var body: some View {
        LogSheet(title: "Add weight") {
            Section {
                NumberField("Weight", value: $amount, unit: units.weightName)
                DayPicker(day: $day)
            } footer: { Text("Day-to-day changes are normal. The line in Progress is the part to follow.") }
            Button("Add weight") {
                kitchen.diary.save(.weight(LoggedWeight(kilograms: units.kilograms(amount ?? 0), loggedAt: .now)), on: day)
                dismiss()
            }
            .wideAction()
            .disabled(!units.isWeight(amount))
        }
    }
}
private extension Units {
    /// The range the log accepts.
    func isWeight(_ shown: Double?) -> Bool { shown.map { (1...1000).contains(kilograms($0)) } ?? false }
}

/// Changes or removes something already logged.
struct EntryEditor: View {
    let entry: LogEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch entry.details {
        case .food(let food):
            if food.count == nil {
                NavigationStack {
                    TypedFoodScreen(changing: entry, food, done: { dismiss() })
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
                        .toolbar { ToolbarItem(placement: .destructiveAction) { RemoveButton(entry: entry) } }
                }
            } else { FoodEditor(entry: entry, food: food) }
        case .drink(let drink): DrinkEditor(entry: entry, drink: drink)
        case .weight(let weight): WeightEditor(entry: entry, weight: weight)
        case .exercise: ExerciseSheet(day: entry.day, entry: entry)
        }
    }
}
struct RemoveButton: View {
    let entry: LogEntry
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button("Remove", systemImage: "trash", role: .destructive) {
            kitchen.diary.remove(entry)
            dismiss()
        }
    }
}

private struct FoodEditor: View {
    let entry: LogEntry, food: LoggedFood
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var count: Double?
    @State private var meal: Meal
    @State private var day: Day

    init(entry: LogEntry, food: LoggedFood) {
        (self.entry, self.food) = (entry, food)
        _count = State(initialValue: food.count)
        _meal = State(initialValue: food.meal)
        _day = State(initialValue: entry.day)
    }
    private var changed: LoggedFood {
        var changed = count.map(food.with(count:)) ?? food
        changed.meal = meal
        return changed
    }
    var body: some View {
        NavigationStack {
            FoodDetails(name: food.name, brand: food.brand, amounts: changed.amounts, day: day) {
                if let portion = food.portion { BoxedText(label: "Serving size", text: portion) }
                BoxedNumber("Number of servings", value: $count)
                BoxedMeal(meal: $meal)
                DayPicker(day: $day)
            } more: {
                Section { RemoveButton(entry: entry) } footer: { if food.estimated == true { Text(food.recipeID == nil ? "An estimate." : "Estimated from the ingredients.") } }
            }
            .navigationTitle("Change food")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        kitchen.diary.save(.food(changed), on: day, replacing: entry)
                        dismiss()
                    }
                    .disabled((count ?? 0) <= 0)
                }
            }
        }
    }
}

private struct DrinkEditor: View {
    let entry: LogEntry, drink: LoggedDrink
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double?
    @State private var countsAsWater: Bool
    @State private var day: Day
    private let units = Units()

    init(entry: LogEntry, drink: LoggedDrink) {
        (self.entry, self.drink) = (entry, drink)
        _amount = State(initialValue: Units().volume(drink.milliliters))
        _countsAsWater = State(initialValue: drink.countsAsWater)
        _day = State(initialValue: entry.day)
    }
    private var milliliters: Double { units.milliliters(amount ?? 0) }
    var body: some View {
        LogSheet(title: drink.name) {
            Section {
                NumberField("Amount", value: $amount, unit: units.volumeName)
                Toggle("Count toward water", isOn: $countsAsWater)
                DayPicker(day: $day)
            }
            Button("Save") {
                var changed = drink
                changed.amounts = drink.amounts.scaled(by: milliliters / drink.milliliters)
                changed.milliliters = milliliters
                changed.countsAsWater = countsAsWater
                kitchen.diary.save(.drink(changed), on: day, replacing: entry)
                dismiss()
            }
            .wideAction()
            .disabled(milliliters <= 0 || milliliters > 20_000)
            Section { RemoveButton(entry: entry) }
        }
    }
}

private struct WeightEditor: View {
    let entry: LogEntry, weight: LoggedWeight
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double?
    @State private var day: Day
    private let units = Units()

    init(entry: LogEntry, weight: LoggedWeight) {
        (self.entry, self.weight) = (entry, weight)
        _amount = State(initialValue: (Units().weight(weight.kilograms) * 10).rounded() / 10)
        _day = State(initialValue: entry.day)
    }
    var body: some View {
        LogSheet(title: "Weight") {
            Section {
                NumberField("Weight", value: $amount, unit: units.weightName)
                DayPicker(day: $day)
            }
            Button("Save") {
                kitchen.diary.save(.weight(LoggedWeight(kilograms: units.kilograms(amount ?? 0), loggedAt: weight.loggedAt)), on: day, replacing: entry)
                dismiss()
            }
            .wideAction()
            .disabled(!units.isWeight(amount))
            Section { RemoveButton(entry: entry) }
        }
    }
}

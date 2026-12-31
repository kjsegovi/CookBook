import SwiftUI

/// One food: how much of it, what is in it, and its share of the day's goals.
struct FoodDetails<Rows: View, More: View>: View {
    let name: String, brand: String?, amounts: Amounts, day: Day
    @ViewBuilder let rows: Rows
    @ViewBuilder let more: More
    @Environment(Kitchen.self) private var kitchen

    /// Always shown, even when a food doesn't list them.
    private static var main: [Nutrient] { [.calories, .fat, .carbs, .protein] }
    private static var facts: [Nutrient] { [.calories, .fat, .saturatedFat, .monounsaturatedFat, .polyunsaturatedFat, .cholesterol, .sodium, .carbs, .fiber, .sugar, .protein, .caffeine, .alcohol] + Nutrient.vitaminsAndMinerals.filter { $0 != .sodium } }
    private static var inner: Set<Nutrient> { [.saturatedFat, .monounsaturatedFat, .polyunsaturatedFat, .fiber, .sugar] }

    var body: some View {
        let goals = kitchen.goals(on: day), withGoals = ([.calories] + Nutrient.ringOrder).filter { goals[$0] != nil && amounts[$0] != nil }
        List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.heading(.title3)).accessibilityAddTraits(.isHeader)
                    if let brand, !brand.isEmpty { Text(brand).font(.subheadline).foregroundStyle(.muted) }
                }
                .padding(.vertical, 2)
                rows
            }
            Section { RingAndMacros(amounts: amounts) }
            if !withGoals.isEmpty {
                Section {
                    Text(day == .today ? "Share of today’s goals" : "Share of the day’s goals").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(withGoals) { nutrient in
                        let amount = amounts[nutrient] ?? 0, goal = goals[nutrient] ?? 1
                        VStack(spacing: 6) {
                            LabeledContent(nutrient.name) { Text((amount / goal).formatted(.percent.precision(.fractionLength(0)))).fontWeight(.semibold).foregroundStyle(Color.primary) }
                            GoalBar(share: GoalBar.share(amount, of: goal), tint: nutrient.color)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .listRowSeparator(.hidden)
            }
            more
            Section {
                Text("Nutrition facts").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(Self.facts.filter { amounts[$0] != nil || Self.main.contains($0) }) { nutrient in
                    LabeledContent { Text(amounts[nutrient].map(nutrient.text) ?? "Not listed") } label: {
                        Text(nutrient.name).fontWeight(Self.main.contains(nutrient) ? .semibold : .regular).padding(.leading, Self.inner.contains(nutrient) ? 16 : 0)
                    }
                }
            }
        }
        .listSectionSpacing(12)
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationBarTitleDisplayMode(.inline)
    }
}
extension FoodDetails where More == EmptyView {
    init(name: String, brand: String?, amounts: Amounts, day: Day, @ViewBuilder rows: () -> Rows) {
        self.init(name: name, brand: brand, amounts: amounts, day: day, rows: rows) { EmptyView() }
    }
}

/// A value to change, in an outlined box at the end of its row.
private struct ValueBox: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundStyle(.accent).padding(.horizontal, 12).padding(.vertical, 7)
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.muted.opacity(0.5)) }
    }
}
struct BoxedNumber: View {
    let label: String
    @Binding var value: Double?
    @State private var text: String
    init(_ label: String, value: Binding<Double?>) {
        self.label = label
        _value = value
        _text = State(initialValue: NumberField.text(value.wrappedValue))
    }
    var body: some View {
        HStack {
            Text(label)
            Spacer(minLength: 8)
            TextField("0", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                .fixedSize().frame(minWidth: 32, alignment: .trailing).modifier(ValueBox()).accessibilityLabel(label)
        }
        .onChange(of: text) { _, new in value = NumberField.number(new) }
        .onChange(of: value) { _, new in if NumberField.number(text) != new { text = NumberField.text(new) } }
    }
}
struct BoxedChoice<Choice: Hashable>: View {
    let label: String, choices: [Choice], name: (Choice) -> String
    @Binding var selection: Choice
    var body: some View {
        HStack {
            Text(label)
            Spacer(minLength: 8)
            Menu {
                Picker(label, selection: $selection) { ForEach(choices, id: \.self) { Text(name($0)).tag($0) } }
            } label: { Text(name(selection)).multilineTextAlignment(.trailing).modifier(ValueBox()) }
            .accessibilityLabel(label).accessibilityValue(name(selection))
        }
    }
}
struct BoxedMeal: View {
    @Binding var meal: Meal
    var body: some View { BoxedChoice(label: "Meal", choices: Meal.allCases, name: \.title, selection: $meal) }
}
/// An amount that can't change, in the same place.
struct BoxedText: View {
    let label: String, text: String
    var body: some View { LabeledContent(label) { Text(text).multilineTextAlignment(.trailing) } }
}

/// How much of a food was eaten.
struct FoodAmountScreen: View {
    @State var food: Food
    let day: Day
    @State var meal: Meal
    let done: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var portion: Food.Portion
    @State private var count: Double? = 1
    @State private var isDrink: Bool
    @State private var countsAsWater = false

    init(food: Food, day: Day, meal: Meal, done: @escaping () -> Void) {
        self.day = day
        self.done = done
        _food = State(initialValue: food)
        _meal = State(initialValue: meal)
        _portion = State(initialValue: food.choices[0])
        _isDrink = State(initialValue: food.basis == .ml)
    }
    private var quantity: Double { portion.quantity * (count ?? 0) }
    private var canSave: Bool { quantity > 0 && quantity <= 20_000 }

    var body: some View {
        FoodDetails(name: food.name, brand: food.brand, amounts: food.amounts(quantity), day: day) {
            BoxedChoice(label: "Serving size", choices: food.choices, name: \.label, selection: $portion)
            BoxedNumber("Number of servings", value: $count)
            if food.basis == .ml { Toggle("This is a drink", isOn: $isDrink) }
            if isDrink { Toggle("Count toward water", isOn: $countsAsWater) } else { BoxedMeal(meal: $meal) }
        } more: {
            Section {} footer: { Text(food.isFromVolunteers ? "From Open Food Facts, which volunteers fill in. Check it against the package." : "From USDA FoodData Central.") }
        }
        .navigationTitle("Add food")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(action: save) { Text("Log").foregroundStyle(.white) }.buttonStyle(.borderedProminent).tint(.action).disabled(!canSave) } }
        .task {
            // Search results list few measures; the full record knows "1 cup" and "1 large".
            guard !food.isFromVolunteers, let full = try? await kitchen.server.fullFood(food.id), !full.portions.isEmpty else { return }
            let known = Set(food.portions.map(\.label))
            food.portions += full.portions.filter { !known.contains($0.label) }
        }
    }
    private func save() {
        guard let count, canSave else { return }
        if isDrink {
            let drink = LoggedDrink(name: food.name, milliliters: quantity, countsAsWater: countsAsWater, amounts: food.amounts(quantity), loggedAt: .now)
            kitchen.diary.save(.drink(drink), on: day)
        } else { kitchen.diary.save(.food(food.logged(portion, count: count, meal: meal)), on: day) }
        done()
    }
}

/// Something logged before, in the same or another amount.
struct AgainScreen: View {
    let food: LoggedFood, day: Day
    @State var meal: Meal
    let done: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var count: Double?

    init(food: LoggedFood, day: Day, meal: Meal, done: @escaping () -> Void) {
        (self.food, self.day, self.done) = (food, day, done)
        _meal = State(initialValue: meal)
        _count = State(initialValue: food.count)
    }
    private var changed: LoggedFood { count.map(food.with(count:)) ?? food }

    var body: some View {
        FoodDetails(name: food.name, brand: food.brand, amounts: changed.amounts, day: day) {
            if let portion = food.portion {
                BoxedText(label: "Serving size", text: portion)
                BoxedNumber("Number of servings", value: $count)
            }
            BoxedMeal(meal: $meal)
        }
        .navigationTitle("Add food")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    kitchen.diary.save(.food(changed.now(meal)), on: day)
                    done()
                } label: { Text("Log").foregroundStyle(.white) }
                .buttonStyle(.borderedProminent).tint(.action)
                .disabled(food.count != nil && (count ?? 0) <= 0)
            }
        }
    }
}

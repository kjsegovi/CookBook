import Charts
import SwiftUI

/// The day's calories by meal, its macros, and everything else its foods list.
struct NutritionScreen: View {
    let day: Day
    @Environment(Kitchen.self) private var kitchen
    @State private var tab = Tab.calories
    private enum Tab: String, CaseIterable { case calories = "Calories", macros = "Macros", nutrients = "Nutrients" }
    private var goals: Goals { kitchen.diary.log.goals.values }

    var body: some View {
        let totals = DayTotals(day: day, entries: kitchen.diary.entries(on: day))
        List {
            TabStrip(choices: Tab.allCases, name: \.rawValue, selection: $tab).onPage()
            switch tab {
            case .calories: calories(totals)
            case .macros:
                Section { RingAndMacros(amounts: totals.amounts) }
                Section { ForEach(Nutrient.ringOrder) { row($0, totals) } }
            case .nutrients:
                Section { ForEach(Nutrient.label) { row($0, totals) } }
                Section { ForEach(Nutrient.vitaminsAndMinerals) { row($0, totals) } } header: { Text("Vitamins and minerals") } footer: {
                    Text("Many packages and recipes don’t list every vitamin. Those show as “Not listed”, never as zero. Percentages use your own goals, or the daily values on US food labels where you have none.")
                }
            }
        }
        .listSectionSpacing(12)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .onSky()
        .navigationTitle("Nutrition")
        .navigationSubtitle(day.title)
    }

    private struct Slice: Identifiable { let name: String, calories: Double, color: Color; var id: String { name } }
    @ViewBuilder private func calories(_ totals: DayTotals) -> some View {
        let colors: [Meal: Color] = [.breakfast: .accent, .lunch: .carbs, .dinner: .fat, .snack: .protein]
        let slices = Meal.allCases.map { Slice(name: $0.title, calories: totals.calories(in: $0), color: colors[$0] ?? .accent) } + (totals.drinkCalories > 0 ? [Slice(name: "Drinks", calories: totals.drinkCalories, color: .muted)] : [])
        let eaten = totals.amounts[.calories] ?? 0, highest = totals.highest()
        Section {
            Ring(parts: slices.map { Ring.Part(id: $0.id, share: eaten > 0 ? $0.calories / eaten : 0, color: $0.color) }, width: 26)
                .frame(width: 170, height: 170)
                .overlay {
                    VStack(spacing: 0) {
                        Text(Nutrient.calories.text(eaten)).font(.heading(.title))
                        Text(day == .today ? "eaten today" : "eaten").font(.footnote).foregroundStyle(.muted)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8).listRowSeparator(.hidden)
                .accessibilityElement(children: .combine)
            ForEach(slices) { slice in
                HStack(spacing: 10) {
                    Circle().fill(slice.calories > 0 ? slice.color : .track).frame(width: 12, height: 12).accessibilityHidden(true)
                    Text(slice.name)
                    Spacer()
                    Text(Nutrient.calories.text(slice.calories)).fontWeight(.semibold)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if !highest.isEmpty {
            Section {
                Text("Highest in calories").font(.headline).accessibilityAddTraits(.isHeader).listRowSeparator(.hidden)
                ForEach(Array(highest.enumerated()), id: \.offset) { _, food in
                    LabeledContent(food.name) { Text(Nutrient.calories.text(food.amounts[.calories] ?? 0)).fontWeight(.semibold).foregroundStyle(Color.primary) }
                }
            }
        }
    }
    private func row(_ nutrient: Nutrient, _ totals: DayTotals) -> some View {
        let amount = totals.amounts[nutrient], listing = totals.listing(nutrient), goal = goals[nutrient] ?? nutrient.dailyValue
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(nutrient.name) {
                if let amount {
                    let share = goal.map { ", " + (amount / $0).formatted(.percent.precision(.fractionLength(0))) } ?? ""
                    Text(nutrient.text(amount) + share)
                } else { Text("Not listed") }
            }
            if let amount, let goal { GoalBar(share: GoalBar.share(amount, of: goal), tint: nutrient.color, height: 6) }
            if let own = goals[nutrient] { Text("\(nutrient.isLimit ? "Limit" : "Goal") \(nutrient.text(own))").font(.caption).foregroundStyle(.muted) }
            if amount != nil, listing.known < listing.of { Text("Listed by \(listing.known) of \(listing.of) foods").font(.caption).foregroundStyle(.muted) }
        }
        .accessibilityElement(children: .combine)
    }
}

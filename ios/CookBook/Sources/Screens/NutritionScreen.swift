import SwiftUI

/// Everything the day's food lists, next to the person's own goals, or what US labels call a day's worth.
struct NutritionScreen: View {
    let title: String, totals: DayTotals
    @Environment(Kitchen.self) private var kitchen
    private var goals: Goals { kitchen.diary.log.goals.values }

    var body: some View {
        List {
            Section { AmountSummary(amounts: totals.amounts).padding(.vertical, 4) }
            Section { ForEach(Nutrient.label, content: row) }
            Section {
                ForEach(Nutrient.vitaminsAndMinerals, content: row)
            } header: { Text("Vitamins and minerals") } footer: {
                Text("Many packages and recipes don’t list every vitamin. Those show as “Not listed”, never as zero. Percentages use your own goals, or the daily values on US food labels where you have none.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Full nutrition")
        .navigationSubtitle(title)
    }

    private func row(_ nutrient: Nutrient) -> some View {
        let amount = totals.amounts[nutrient], listing = totals.listing(nutrient), goal = goals[nutrient] ?? nutrient.dailyValue
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(nutrient.name) {
                if let amount {
                    let share = goal.map { ", " + (amount / $0).formatted(.percent.precision(.fractionLength(0))) } ?? ""
                    Text(nutrient.text(amount) + share)
                } else { Text("Not listed") }
            }
            if let amount, let goal { ProgressView(value: min(amount / goal, 1)).accessibilityHidden(true) }
            if let own = goals[nutrient] { Text("\(nutrient.isLimit ? "Limit" : "Goal") \(nutrient.text(own))").font(.caption).foregroundStyle(.muted) }
            if amount != nil, listing.known < listing.of { Text("Listed by \(listing.known) of \(listing.of) foods").font(.caption).foregroundStyle(.muted) }
        }
        .accessibilityElement(children: .combine)
    }
}

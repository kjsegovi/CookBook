import SwiftUI

/// Everything the day's food lists, with what US labels call a day's worth.
struct NutritionScreen: View {
    let title: String, totals: DayTotals

    var body: some View {
        List {
            Section { AmountSummary(amounts: totals.amounts).padding(.vertical, 4) }
            Section { ForEach(Nutrient.label, content: row) }
            Section {
                ForEach(Nutrient.vitaminsAndMinerals, content: row)
            } header: { Text("Vitamins and minerals") } footer: {
                Text("Many packages and recipes don’t list every vitamin. Those show as “Not listed”, never as zero. Percentages use the daily values on US food labels.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Full nutrition")
        .navigationSubtitle(title)
    }

    private func row(_ nutrient: Nutrient) -> some View {
        let amount = totals.amounts[nutrient], listing = totals.listing(nutrient)
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(nutrient.name) {
                if let amount {
                    let share = nutrient.dailyValue.map { ", " + (amount / $0).formatted(.percent.precision(.fractionLength(0))) } ?? ""
                    Text(nutrient.text(amount) + share)
                } else { Text("Not listed") }
            }
            if let amount, let daily = nutrient.dailyValue { ProgressView(value: min(amount / daily, 1)).accessibilityHidden(true) }
            if amount != nil, listing.known < listing.of { Text("Listed by \(listing.known) of \(listing.of) foods").font(.caption).foregroundStyle(.muted) }
        }
        .accessibilityElement(children: .combine)
    }
}

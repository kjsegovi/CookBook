import Charts
import SwiftUI

struct ProgressScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @State private var range = Range.month
    @State private var isAddingWeight = false

    private static let shown: [Nutrient] = [.calories, .protein, .carbs, .fat, .fiber, .sodium]
    enum Range: String, CaseIterable, Identifiable {
        case week = "Week", month = "Month", year = "Year"
        var id: String { rawValue }
        var days: Int {
            switch self {
            case .week: 7
            case .month: 30
            case .year: 365
            }
        }
    }

    var body: some View {
        let diary = kitchen.diary, goals = diary.log.goals.values
        let first = Day.today.adding(1 - range.days), days = diary.totals(from: first, through: .today)
        NavigationStack {
            List {
                Picker("Time", selection: $range) { ForEach(Range.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                if !goals.hidesWeight {
                    Section {
                        WeightChart(weights: kitchen.weights, first: first, goal: goals.weightKilograms)
                        Button("Add weight", systemImage: "plus") { isAddingWeight = true }
                    } header: { Text("Weight") } footer: { Text("Day-to-day changes are normal. The line is the part to follow. You can hide weight in Goals and privacy.") }
                }
                Section("Calories") { CalorieChart(days: days, first: first, goal: goals[.calories]) }
                Section {
                    let usual = UsualDay(days)
                    ForEach(Self.shown) { nutrient in
                        LabeledContent(nutrient.name, value: usual.amounts[nutrient].map(nutrient.text) ?? "Not listed")
                    }
                    LabeledContent("Water", value: usual.waterMilliliters.map { Units().volumeText($0) } ?? "Nothing logged")
                } header: { Text("A usual day") } footer: { Text("The average of the days you logged. Days without anything are left out.") }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("Progress")
            .refreshable { await diary.sync() }
            .sheet(isPresented: $isAddingWeight) { WeightSheet(day: .today) }
        }
    }
}

/// Averages over the days that have something logged.
struct UsualDay {
    let amounts: Amounts, waterMilliliters: Double?
    init(_ days: [DayTotals]) {
        let eaten = days.filter { $0.entries.contains { $0.food != nil } }, drunk = days.map(\.waterMilliliters).filter { $0 > 0 }
        var average = Amounts()
        // Divided first: a year of milligrams added up goes past the largest amount.
        for day in eaten { average.add(day.amounts.scaled(by: 1 / Double(eaten.count))) }
        amounts = average
        waterMilliliters = drunk.isEmpty ? nil : drunk.reduce(0, +) / Double(drunk.count)
    }
}

/// From `first` through today, with half a day of room at each end.
private func chartDates(from first: Day) -> ClosedRange<Date> {
    first.date.addingTimeInterval(-43_200)...Day.today.date.addingTimeInterval(43_200)
}

private struct WeightChart: View {
    let weights: [DayWeight], first: Day, goal: Double?
    private let units = Units()

    var body: some View {
        let shown = weights.filter { $0.day >= first }, trend = WeightTrend.averages(weights).filter { $0.day >= first }
        if shown.isEmpty {
            Text("No weight logged in this time.").foregroundStyle(.muted)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let last = trend.last { Text("7-day average, \(units.weightText(last.kilograms))").font(.subheadline.weight(.semibold)).foregroundStyle(.accent) }
                Chart {
                    ForEach(shown) { PointMark(x: .value("Day", $0.day.date), y: .value("Weight", units.weight($0.kilograms))).foregroundStyle(Color.accent.opacity(0.35)) }
                    ForEach(trend) { LineMark(x: .value("Day", $0.day.date), y: .value("Average", units.weight($0.kilograms))).foregroundStyle(Color.accent) }
                    if let goal { RuleMark(y: .value("Goal", units.weight(goal))).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.muted) }
                }
                .chartXScale(domain: chartDates(from: first))
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 200)
            }
            .padding(.vertical, 4)
        }
    }
}
enum WeightTrend {
    /// For each day with a weight, the average of the ones from the week ending that day.
    static func averages(_ weights: [DayWeight]) -> [DayWeight] {
        weights.map { point in
            let start = point.day.adding(-6), week = weights.filter { $0.day >= start && $0.day <= point.day }
            return DayWeight(day: point.day, kilograms: week.map(\.kilograms).reduce(0, +) / Double(week.count))
        }
    }
}

private struct CalorieChart: View {
    let days: [DayTotals], first: Day, goal: Double?
    var body: some View {
        let shown = days.filter { ($0.amounts[.calories] ?? 0) > 0 }
        if shown.isEmpty {
            Text("Nothing logged in this time.").foregroundStyle(.muted)
        } else {
            Chart {
                ForEach(shown) { BarMark(x: .value("Day", $0.day.date, unit: .day), y: .value("Calories", $0.amounts[.calories] ?? 0)).foregroundStyle(Color.accent) }
                if let goal {
                    RuleMark(y: .value("Goal", goal)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.muted)
                        .annotation(position: .top, alignment: .trailing) { Text("Your goal, \(Nutrient.calories.text(goal))").font(.caption).foregroundStyle(.muted) }
                }
            }
            .chartXScale(domain: chartDates(from: first))
            .frame(height: 200)
            .padding(.vertical, 4)
        }
    }
}

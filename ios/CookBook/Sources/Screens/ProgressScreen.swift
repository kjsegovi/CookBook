import Charts
import SwiftUI

struct ProgressScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @State private var tab = Tab.overview
    @State private var range = Range.month
    @State private var isAddingWeight = false
    @State private var showsGoals = false

    private enum Tab: String { case overview = "Overview", calories = "Calories", nutrients = "Nutrients", macros = "Macros", steps = "Steps", weight = "Weight" }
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
        let hidesWeight = kitchen.diary.log.goals.values.hidesWeight
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TabStrip(choices: [.overview, .calories, .nutrients, .macros, .steps] + (hidesWeight ? [] : [.weight]), name: \.rawValue, selection: $tab)
                    switch tab {
                    case .overview: overview(hidesWeight)
                    case .calories: ranged { days, first in chartCard(.calories, days, first) }
                    case .macros: ranged { days, first in ForEach(Nutrient.ringOrder) { chartCard($0, days, first) } }
                    case .nutrients: ranged { days, _ in usualCard(days) }
                    case .steps: steps
                    case .weight: weight
                    }
                    Button("Manage my goals") { showsGoals = true }.font(.body.weight(.semibold)).buttonStyle(.borderless).frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            .onSky()
            .navigationTitle("Progress")
            .refreshable { await kitchen.diary.sync() }
            .sheet(isPresented: $isAddingWeight) { WeightSheet(day: .today) }
            .sheet(isPresented: $showsGoals) { GoalsScreen() }
            .onChange(of: hidesWeight) { if hidesWeight, tab == .weight { tab = .overview } }
        }
    }

    // Overview ---------------------------------------------------------------
    @ViewBuilder private func overview(_ hidesWeight: Bool) -> some View {
        let days = kitchen.diary.totals(from: Day.today.adding(-6), through: .today), goals = kitchen.diary.log.goals.values
        VStack(alignment: .leading, spacing: 12) {
            cardTitle("Calories") { tab = .calories }
            WeekCard(nutrient: .calories, days: days, goal: goals[.calories], showsName: false)
        }
        .card()
        if !hidesWeight { weightCard(goals.weightKilograms) }
        VStack(alignment: .leading, spacing: 14) {
            cardTitle("Macros") { tab = .macros }
            ForEach(Nutrient.ringOrder) { nutrient in
                if nutrient != .carbs { Divider() }
                WeekCard(nutrient: nutrient, days: days, goal: goals[nutrient], showsName: true)
            }
        }
        .card()
    }
    private func cardTitle(_ name: String, _ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack {
                Text(name).font(.heading(.title3))
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Shows more")
    }
    private func weightCard(_ goal: Double?) -> some View {
        let first = Day.today.adding(-29), weights = kitchen.weights, month = weights.filter { $0.day >= first }
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                cardTitle("Weight") { tab = .weight }
                if let start = month.first, let last = month.last {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 18) { weightFacts(start, last); WeightLine(weights: month).frame(minWidth: 150, minHeight: 130) }
                        VStack(alignment: .leading, spacing: 12) { weightFacts(start, last); WeightLine(weights: month).frame(height: 130) }
                    }
                } else { Text(weights.isEmpty ? "No weight logged yet." : "You haven’t logged weight in a while.").font(.subheadline).foregroundStyle(.muted) }
            }
            .padding(16)
            Button { isAddingWeight = true } label: {
                HStack { Text("Log my weight").fontWeight(.semibold); Spacer(); Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).accessibilityHidden(true) }
                    .foregroundStyle(.accent).padding(16).background(.wash).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .background(.card).clipShape(.rect(cornerRadius: 16))
    }
    private func weightFacts(_ start: DayWeight, _ last: DayWeight) -> some View {
        let units = Units(), change = units.weight(last.kilograms) - units.weight(start.kilograms)
        return VStack(alignment: .leading, spacing: 10) {
            fact("Start (\(start.day.date.formatted(.dateTime.month(.abbreviated).day())))", units.weightText(start.kilograms))
            fact("Current", units.weightText(last.kilograms))
            fact("Change", change.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) + " " + units.weightName)
        }
        .fixedSize()
    }
    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.footnote).foregroundStyle(.muted)
            Text(value).font(.headline)
        }
        .accessibilityElement(children: .combine)
    }

    // The other tabs -----------------------------------------------------------
    @ViewBuilder private func ranged(@ViewBuilder _ content: ([DayTotals], Day) -> some View) -> some View {
        let first = Day.today.adding(1 - range.days)
        rangePicker
        content(kitchen.diary.totals(from: first, through: .today), first)
    }
    private var rangePicker: some View {
        Picker("Time", selection: $range) { ForEach(Range.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
    }
    private func chartCard(_ nutrient: Nutrient, _ days: [DayTotals], _ first: Day) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(nutrient.name).font(.headline).foregroundStyle(nutrient == .calories ? Color.primary : nutrient.color).accessibilityAddTraits(.isHeader)
            Text("A usual day, \(UsualDay(days).amounts[nutrient].map(nutrient.text) ?? "not known")").font(.subheadline).foregroundStyle(.muted)
            NutrientChart(nutrient: nutrient, days: days, first: first, goal: kitchen.diary.log.goals.values[nutrient])
        }
        .card()
    }
    private func usualCard(_ days: [DayTotals]) -> some View {
        let usual = UsualDay(days), goals = kitchen.diary.log.goals.values
        return VStack(alignment: .leading, spacing: 14) {
            Text("A usual day").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach([Nutrient.fiber, .sugar, .saturatedFat, .sodium, .cholesterol, .potassium, .calcium, .iron, .vitaminC, .vitaminD]) { nutrient in
                let goal = goals[nutrient] ?? nutrient.dailyValue
                VStack(spacing: 6) {
                    LabeledContent(nutrient.name, value: usual.amounts[nutrient].map(nutrient.text) ?? "Not listed")
                    if let amount = usual.amounts[nutrient], let goal { GoalBar(share: GoalBar.share(amount, of: goal), tint: nutrient.color, height: 6) }
                }
                .accessibilityElement(children: .combine)
            }
            LabeledContent("Water", value: usual.waterMilliliters.map { Units().volumeText($0) } ?? "Nothing logged")
            Text("The average of the days you logged. Days without anything are left out.").font(.footnote).foregroundStyle(.muted)
        }
        .card()
    }
    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            if kitchen.health.isOn(.steps), !kitchen.health.steps.isEmpty { StepChart(steps: kitchen.health.steps, last: .today, goal: kitchen.diary.log.goals.values.steps) }
            else { Text("Steps come from Apple Health once you connect it.").foregroundStyle(.muted) }
            NavigationLink("Steps and exercise") { MovementScreen(day: .today) }.fontWeight(.semibold).buttonStyle(.borderless)
        }
        .card()
    }
    @ViewBuilder private var weight: some View {
        rangePicker
        VStack(alignment: .leading, spacing: 10) {
            WeightChart(weights: kitchen.weights, first: Day.today.adding(1 - range.days), goal: kitchen.diary.log.goals.values.weightKilograms)
            Button("Log my weight", systemImage: "plus") { isAddingWeight = true }.fontWeight(.semibold).buttonStyle(.borderless).frame(minHeight: 44)
            Text("Day-to-day changes are normal. The line is the part to follow. You can hide weight in your goals.").font(.footnote).foregroundStyle(.muted)
        }
        .card()
    }
}

/// The last seven days of one nutrient: the average, and a bar for each day.
private struct WeekCard: View {
    let nutrient: Nutrient, days: [DayTotals], goal: Double?, showsName: Bool
    var body: some View {
        let average = UsualDay(days).amounts[nutrient], values = Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0.amounts[nutrient] ?? 0) })
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if showsName { Text(nutrient.name).font(.headline).foregroundStyle(nutrient.color).padding(.bottom, 4) }
                Text("7-day avg").font(.footnote).foregroundStyle(.muted)
                Text(average.map { nutrient.text($0) + (nutrient == .calories ? " cal" : "") } ?? "–").font(.headline)
            }
            Spacer(minLength: 0)
            WeekBars(values: values, goal: goal, tint: nutrient.color, height: showsName ? 76 : 100)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(nutrient.name), 7-day average").accessibilityValue(average.map(nutrient.text) ?? "Nothing logged")
    }
}

/// A plain line through a month of weights, ending in a dot.
private struct WeightLine: View {
    let weights: [DayWeight]
    var body: some View {
        let units = Units()
        Chart {
            ForEach(weights) { LineMark(x: .value("Day", $0.day.date), y: .value("Weight", units.weight($0.kilograms))).foregroundStyle(Color.accent).lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round)) }
            if let last = weights.last { PointMark(x: .value("Day", last.day.date), y: .value("Weight", units.weight(last.kilograms))).foregroundStyle(Color.accent) }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        // Room for the last date to end inside the card.
        .chartXScale(range: .plotDimension(startPadding: 4, endPadding: 20))
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 2)) { AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
        .accessibilityHidden(true)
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

private struct NutrientChart: View {
    let nutrient: Nutrient, days: [DayTotals], first: Day, goal: Double?
    var body: some View {
        let shown = days.filter { ($0.amounts[nutrient] ?? 0) > 0 }
        if shown.isEmpty {
            Text("Nothing logged in this time.").foregroundStyle(.muted)
        } else {
            Chart {
                ForEach(shown) { BarMark(x: .value("Day", $0.day.date, unit: .day), y: .value(nutrient.name, $0.amounts[nutrient] ?? 0)).foregroundStyle(nutrient.color) }
                if let goal {
                    RuleMark(y: .value("Goal", goal)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.muted)
                        .annotation(position: .top, alignment: .trailing) { Text("Your goal, \(nutrient.text(goal))").font(.caption).foregroundStyle(.muted) }
                }
            }
            .chartXScale(domain: chartDates(from: first))
            .frame(height: 200)
            .padding(.vertical, 4)
        }
    }
}

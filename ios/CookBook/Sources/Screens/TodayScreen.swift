import Combine
import SwiftUI

struct TodayScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.scenePhase) private var scenePhase
    @State private var day = Day.today
    /// The day it was when `day` was last checked.
    @State private var lastToday = Day.today
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable, Equatable {
        // Each remembers the day it was opened for, in case midnight passes meanwhile.
        case add(Meal, Day), drink(Day), weight(Day), goals, edit(LogEntry)
        var id: String {
            switch self {
            case .add(let meal, _): "add-" + meal.rawValue
            case .drink: "drink"
            case .weight: "weight"
            case .goals: "goals"
            case .edit(let entry): entry.id.uuidString
            }
        }
    }

    var body: some View {
        let diary = kitchen.diary, totals = DayTotals(day: day, entries: diary.entries(on: day))
        NavigationStack {
            List {
                if let problem = diary.problem, diary.log.unsentCount > 0 {
                    Label(problem, systemImage: "wifi.slash").font(.callout).foregroundStyle(.muted)
                }
                Section {
                    DaySummary(totals: totals, goals: diary.log.goals.values, setGoal: { sheet = .goals })
                    NavigationLink("Full nutrition") { NutritionScreen(title: day.title, totals: totals) }
                }
                WaterSection(totals: totals, goal: diary.log.goals.values.waterMilliliters, day: day, another: { sheet = .drink(day) }, edit: { sheet = .edit($0) })
                ForEach(Meal.allCases) { meal in
                    MealSection(meal: meal, entries: totals.entries.filter { $0.food?.meal == meal }, add: { sheet = .add(meal, day) }, edit: { sheet = .edit($0) })
                }
                if !diary.log.goals.values.hidesWeight {
                    Section("Weight") {
                        ForEach(totals.entries.filter { $0.weight != nil }) { entry in
                            EntryRow(name: "Weight", detail: nil, value: entry.weight.map { Units().weightText($0.kilograms) }) { sheet = .edit(entry) }
                                .swipeActions { DeleteButton(entry: entry) }
                        }
                        Button("Add weight", systemImage: "plus") { sheet = .weight(day) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle(day.title)
            .refreshable { await diary.sync() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Day before", systemImage: "chevron.left") { day = day.adding(-1) } }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Day after", systemImage: "chevron.right") { day = day.adding(1) }.disabled(day >= .today)
                }
                ToolbarItem(placement: .primaryAction) { Button("Add food", systemImage: "plus") { sheet = .add(.at(), day) } }
                ToolbarItem(placement: .primaryAction) { Button("Goals and privacy", systemImage: "person.crop.circle") { sheet = .goals } }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .add(let meal, let day): AddFoodScreen(day: day, meal: meal)
                case .drink(let day): DrinkSheet(day: day)
                case .weight(let day): WeightSheet(day: day)
                case .goals: GoalsScreen()
                case .edit(let entry): EntryEditor(entry: entry)
                }
            }
        }
        // A phone left open overnight moves on to the new day.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            moveToToday()
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { moveToToday() } }
    }
    /// Someone looking at another day on purpose stays there.
    private func moveToToday() {
        if day == lastToday { day = .today }
        lastToday = .today
    }
}

private struct DaySummary: View {
    let totals: DayTotals, goals: Goals
    let setGoal: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    private var left: String? {
        guard let goal = goals[.calories] else { return nil }
        let left = goal - (totals.amounts[.calories] ?? 0)
        return left > 0 ? "About \(Nutrient.calories.text(left)) left" : "Your bowl is full for today"
    }
    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .center, spacing: 20))
        layout {
            VStack(alignment: .leading, spacing: 8) {
                BowlView(amounts: totals.amounts, goal: goals[.calories]).frame(maxWidth: 200)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) { calories }
                    VStack(alignment: .leading, spacing: 0) { calories }
                }
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 10) {
                macroRow(.fat, .cream)
                macroRow(.carbs, .grain)
                macroRow(.protein, .accent)
                if let left { Text(left).font(.footnote).foregroundStyle(.muted) }
                else { Button("Set a goal", action: setGoal).font(.footnote).buttonStyle(.borderless) }
            }
        }
        .padding(.vertical, 8)
    }
    @ViewBuilder private var calories: some View {
        Text(Nutrient.calories.text(totals.amounts[.calories] ?? 0)).font(.heading(.title))
        Text(goals[.calories].map { "of \(Nutrient.calories.text($0)) calories" } ?? "calories").font(.footnote).foregroundStyle(.muted)
    }
    private func macroRow(_ nutrient: Nutrient, _ color: Color) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 4).fill(color).stroke(.accent.opacity(0.5), lineWidth: 1).frame(width: 14, height: 14).accessibilityHidden(true)
            Text(nutrient.name).foregroundStyle(.muted)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                Text(nutrient.text(totals.amounts[nutrient] ?? 0)).fontWeight(.semibold)
                if let goal = goals[nutrient] { Text("of \(nutrient.text(goal))").font(.caption).foregroundStyle(.muted) }
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

private struct WaterSection: View {
    let totals: DayTotals, goal: Double?, day: Day
    let another: () -> Void, edit: (LogEntry) -> Void
    @Environment(Kitchen.self) private var kitchen
    private let units = Units()

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(units.volumeText(totals.waterMilliliters)).font(.heading(.title2)).foregroundStyle(.water)
                    if let goal {
                        ProgressView(value: min(totals.waterMilliliters / goal, 1)).tint(.water).accessibilityHidden(true)
                        Text("of \(units.volumeText(goal)) today").font(.footnote).foregroundStyle(.muted)
                    }
                }
                .accessibilityElement(children: .combine)
                ViewThatFits(in: .horizontal) {
                    HStack { glasses }
                    VStack(alignment: .leading) { glasses }
                }
            }
            .padding(.vertical, 4)
            ForEach(totals.entries.filter { $0.drink != nil }) { entry in
                EntryRow(name: entry.drink?.name ?? "", detail: entry.loggedAt.formatted(date: .omitted, time: .shortened), value: entry.drink.map { units.volumeText($0.milliliters) }) { edit(entry) }
                    .swipeActions { DeleteButton(entry: entry) }
            }
            Button("Another amount or drink", systemImage: "plus", action: another)
        } header: { Text("Water and drinks") }
    }
    private var glasses: some View {
        ForEach(units.glasses, id: \.name) { glass in
            Button { kitchen.diary.save(.drink(CommonDrink.water.logged(glass.milliliters, countsAsWater: true)), on: day) } label: {
                VStack(spacing: 0) {
                    Label(units.volumeText(glass.milliliters), systemImage: "plus").font(.subheadline.weight(.semibold))
                    Text(glass.name).font(.caption)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .foregroundStyle(.water)
                .background(.waterWash, in: .rect(cornerRadius: 12))
            }
            // Its own style, so a tap on one button doesn't press the whole row.
            .buttonStyle(.borderless)
            .accessibilityLabel("Add \(units.volumeText(glass.milliliters)) of water")
        }
    }
}

private struct MealSection: View {
    let meal: Meal, entries: [LogEntry]
    let add: () -> Void, edit: (LogEntry) -> Void

    var body: some View {
        Section {
            ForEach(entries) { entry in
                if let food = entry.food {
                    EntryRow(name: food.name, detail: [food.brand, food.portionText].compactMap(\.self).joined(separator: ", "), value: food.amounts[.calories].map(Nutrient.calories.text)) { edit(entry) }
                        .swipeActions { DeleteButton(entry: entry) }
                }
            }
            Button("Add to \(meal.rawValue)", systemImage: "plus", action: add)
        } header: {
            HStack {
                Text(meal.name)
                Spacer()
                let calories = entries.compactMap { $0.amounts[.calories] }.reduce(0, +)
                if calories > 0 { Text("\(Nutrient.calories.text(calories)) calories") }
            }
        }
    }
}

private struct EntryRow: View {
    let name: String, detail: String?, value: String?
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if let detail, !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.muted) }
                }
                Spacer(minLength: 8)
                Text(value ?? "Not known").fontWeight(value == nil ? .regular : .semibold).foregroundStyle(value == nil ? Color.muted : Color.primary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens it to change or remove")
    }
}

private struct DeleteButton: View {
    let entry: LogEntry
    @Environment(Kitchen.self) private var kitchen
    var body: some View { Button("Remove", systemImage: "trash", role: .destructive) { kitchen.diary.remove(entry) } }
}

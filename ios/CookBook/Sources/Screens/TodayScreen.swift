import Combine
import SwiftUI

struct TodayScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.scenePhase) private var scenePhase
    @State private var day = Day.today
    /// The day it was when `day` was last checked.
    @State private var lastToday = Day.today
    @State private var sheet: Sheet?
    @State private var showsMovement = false

    private enum Sheet: Identifiable, Equatable {
        // Each remembers the day it was opened for, in case midnight passes meanwhile.
        case add(Meal, Day, AddFoodScreen.Start?), planned(Recipe, Meal, Day), drink(Day), weight(Day), goals, quiz, week, edit(LogEntry)
        var id: String {
            switch self {
            case .add(let meal, _, let start): "add-" + meal.rawValue + "\(String(describing: start))"
            case .planned(let recipe, let meal, _): meal.rawValue + "-" + recipe.id
            case .drink: "drink"
            case .weight: "weight"
            case .goals: "goals"
            case .quiz: "quiz"
            case .week: "week"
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
                    DaySummary(totals: totals, goals: kitchen.goals(on: day), planned: plannedCalories(totals), setGoal: { sheet = kitchen.planner.saved.choices == nil ? .quiz : .goals })
                    NavigationLink("Full nutrition") { NutritionScreen(title: day.title, totals: totals) }
                }
                if day == .today { WeekReadySection { sheet = .week } }
                WaterSection(totals: totals, goal: diary.log.goals.values.waterMilliliters, day: day, another: { sheet = .drink(day) }, edit: { sheet = .edit($0) })
                MovementSection(day: day)
                ForEach(Meal.allCases) { meal in
                    if let recipe = kitchen.planned(meal, on: day).flatMap({ kitchen.library.byID[$0.recipeId] }) {
                        PlannedMealSection(title: meal == .dinner && day == .today ? "Tonight" : "Planned \(meal.rawValue)", recipe: recipe) { sheet = .planned(recipe, meal, day) }
                    }
                    MealSection(meal: meal, entries: totals.entries.filter { $0.food?.meal == meal }, add: { sheet = .add(meal, day, nil) }, edit: { sheet = .edit($0) })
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
            .navigationDestination(isPresented: $showsMovement) { MovementScreen(day: .today) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Day before", systemImage: "chevron.left") { day = day.adding(-1) } }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Day after", systemImage: "chevron.right") { day = day.adding(1) }.disabled(day >= .today)
                }
                ToolbarItem(placement: .primaryAction) { Button("Add food", systemImage: "plus") { sheet = .add(.at(), day, nil) } }
                ToolbarItem(placement: .primaryAction) { Button("Goals and privacy", systemImage: "person.crop.circle") { sheet = .goals } }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .add(let meal, let day, let start): AddFoodScreen(day: day, meal: meal, start: start)
                case .planned(let recipe, let meal, let day):
                    NavigationStack {
                        LogRecipeScreen(recipe: recipe, day: day, meal: meal, done: { self.sheet = nil })
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { self.sheet = nil } } }
                    }
                case .drink(let day): DrinkSheet(day: day)
                case .weight(let day): WeightSheet(day: day)
                case .goals: GoalsScreen()
                case .quiz: QuizScreen()
                case .week: WeekScreen()
                case .edit(let entry): EntryEditor(entry: entry)
                }
            }
        }
        // A phone left open overnight moves on to the new day.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            moveToToday()
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { moveToToday() } }
        .onChange(of: Wayfinder.shared.place, initial: true) { _, place in if let place { go(to: place) } }
    }
    /// Counts only until some dinner is logged, whether or not it was the planned one.
    private func plannedCalories(_ totals: DayTotals) -> Double? {
        guard !totals.entries.contains(where: { $0.food?.meal == .dinner }) else { return nil }
        return kitchen.plannedDinner(on: day).flatMap { kitchen.library.byID[$0.recipeId]?.nutrition?.calories }
    }
    /// Opens what a widget or control asked for.
    private func go(to place: AppPlace) {
        Wayfinder.shared.place = nil
        day = .today
        showsMovement = place == .movement
        switch place {
        case .today, .movement: sheet = nil
        case .barcode: sheet = .add(.at(), .today, .barcode)
        case .photo: sheet = .add(.at(), .today, .photo)
        case .search: sheet = .add(.at(), .today, .search)
        case .dinner: sheet = .add(.dinner, .today, nil)
        case .tonight: sheet = kitchen.tonight.map { .planned($0, .dinner, .today) } ?? .add(.dinner, .today, nil)
        }
    }
    /// Someone looking at another day on purpose stays there.
    private func moveToToday() {
        if day == lastToday { day = .today }
        lastToday = .today
    }
}

private struct DaySummary: View {
    let totals: DayTotals, goals: Goals
    /// Calories in one serving of the planned dinner, until it is logged.
    let planned: Double?
    let setGoal: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    private var left: String? { goals.calorieLeftText(after: totals.amounts[.calories] ?? 0, planned: planned) }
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
        Text(goals.calorieText.map { "of \($0) calories" } ?? "calories").font(.footnote).foregroundStyle(.muted)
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

/// A meal from the shared plan. Each person logs their own portion.
private struct PlannedMealSection: View {
    let title: String, recipe: Recipe
    let log: () -> Void
    var body: some View {
        Section(title) {
            HStack(spacing: 12) {
                PhotoView(reference: recipe.images.first).frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(recipe.title).font(.headline)
                    Text(recipe.nutrition?.calories.map { "\(Nutrient.calories.text($0)) calories a serving" } ?? "On your shared plan").font(.footnote).foregroundStyle(.muted)
                }
                Spacer(minLength: 8)
                Button("Log", action: log).buttonStyle(.borderedProminent)
            }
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

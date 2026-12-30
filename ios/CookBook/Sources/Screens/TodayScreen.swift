import Combine
import SwiftUI

struct TodayScreen: View {
    @Binding var day: Day
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var width
    /// The day it was when `day` was last checked.
    @State private var lastToday = Day.today
    @State private var sheet: DaySheet?
    @State private var path: [DayPage] = []

    var body: some View {
        let totals = DayTotals(day: day, entries: kitchen.diary.entries(on: day))
        NavigationStack(path: $path) {
            Group {
                // Opened, the phone has room for the day and its diary side by side.
                if width == .regular {
                    HStack(spacing: 0) {
                        page(totals, showsMeals: false)
                        DiaryPage(day: $day, sheet: $sheet, isBeside: true)
                    }
                } else { page(totals, showsMeals: true) }
            }
            .onSky()
            .navigationTitle(day.title)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: DayPage.self) { page in
                switch page {
                case .diary: DiaryPage(day: $day, sheet: $sheet, isBeside: false).background(.paper)
                case .nutrition: NutritionScreen(day: day)
                case .movement: MovementScreen(day: day)
                }
            }
        }
        .sheet(item: $sheet) { DaySheetContent(sheet: $0, close: { sheet = nil }) }
        // A phone left open overnight moves on to the new day.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in moveToToday() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { moveToToday() } }
        .onChange(of: Wayfinder.shared.place, initial: true) { _, place in if let place { go(to: place) } }
    }
    private func page(_ totals: DayTotals, showsMeals: Bool) -> some View {
        ScrollView {
            DaySummaryPage(day: $day, sheet: $sheet, totals: totals, showsMeals: showsMeals, open: { path.append($0) }).padding(.horizontal, 16).padding(.vertical, 12)
        }
        .refreshable { await kitchen.diary.sync() }
    }
    /// Opens what a widget or control asked for.
    private func go(to place: AppPlace) {
        Wayfinder.shared.place = nil
        day = .today
        path = place == .movement ? [.movement] : []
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

enum DayPage: Hashable { case diary, nutrition, movement }

/// What can open over a day. Each remembers the day it was opened for, in case midnight passes meanwhile.
enum DaySheet: Identifiable, Equatable {
    case add(Meal, Day, AddFoodScreen.Start?), planned(Recipe, Meal, Day), copy(Meal?, Day), drink(Day), weight(Day), exercise(Day), goals, quiz, week, edit(LogEntry)
    var id: String {
        switch self {
        case .add(let meal, _, let start): "add-" + meal.rawValue + "\(String(describing: start))"
        case .planned(let recipe, let meal, _): meal.rawValue + "-" + recipe.id
        case .copy(let meal, _): "copy-" + (meal?.rawValue ?? "")
        case .drink: "drink"
        case .weight: "weight"
        case .exercise: "exercise"
        case .goals: "goals"
        case .quiz: "quiz"
        case .week: "week"
        case .edit(let entry): entry.id.uuidString
        }
    }
}
struct DaySheetContent: View {
    let sheet: DaySheet, close: () -> Void
    var body: some View {
        switch sheet {
        case .add(let meal, let day, let start): AddFoodScreen(day: day, meal: meal, start: start)
        case .planned(let recipe, let meal, let day):
            NavigationStack {
                LogRecipeScreen(recipe: recipe, day: day, meal: meal, done: close)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", action: close) } }
            }
        case .copy(let meal, let day): CopyMealSheet(into: meal, on: day)
        case .drink(let day): DrinkSheet(day: day)
        case .weight(let day): WeightSheet(day: day)
        case .exercise(let day): ExerciseSheet(day: day)
        case .goals: GoalsScreen()
        case .quiz: QuizScreen()
        case .week: WeekScreen()
        case .edit(let entry): EntryEditor(entry: entry)
        }
    }
}

/// The day in cards: the week, calories, macros, meals and habits.
private struct DaySummaryPage: View {
    @Binding var day: Day
    @Binding var sheet: DaySheet?
    let totals: DayTotals, showsMeals: Bool
    let open: (DayPage) -> Void
    @Environment(Kitchen.self) private var kitchen

    var body: some View {
        let diary = kitchen.diary
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DayMenu(day: $day)
                Spacer(minLength: 8)
                Button("Goals and privacy", systemImage: "person") { sheet = .goals }
                    .labelStyle(.iconOnly).font(.headline).foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44).background(.card, in: .circle)
                    .buttonStyle(.plain)
            }
            WeekRow(day: $day)
            if let problem = diary.problem, diary.log.unsentCount > 0 {
                Label(problem, systemImage: "wifi.slash").font(.callout).foregroundStyle(.muted)
            }
            CaloriesCard(sum: kitchen.calorieSum(totals), note: note, open: { open(.nutrition) }) { sheet = kitchen.planner.saved.choices == nil ? .quiz : .goals }
            MacrosCard(amounts: totals.amounts, goals: diary.log.goals.values, open: { open(.nutrition) })
            if day == .today { WeekReadyCard { sheet = .week } }
            if showsMeals {
                CardsTitle("Meals", link: "View diary") { open(.diary) }
                VStack(spacing: 8) { ForEach(Meal.allCases) { MealCard(meal: $0, day: day, sheet: $sheet, open: { open(.diary) }) } }
            }
            CardsTitle("Healthy habits")
            HabitCards(totals: totals, sheet: $sheet, openMovement: { open(.movement) })
        }
    }
    /// Said under the bar for a range of calories, or while a planned dinner isn't eaten yet.
    private var note: String? {
        let goals = kitchen.goals(on: day), planned = plannedCalories
        guard goals.caloriesAtMost != nil || planned != nil else { return nil }
        return goals.calorieLeftText(after: totals.amounts[.calories] ?? 0, planned: planned)
    }
    /// Counts only until some dinner is logged, whether or not it was the planned one.
    private var plannedCalories: Double? {
        guard !totals.entries.contains(where: { $0.food?.meal == .dinner }) else { return nil }
        return kitchen.plannedDinner(on: day).flatMap { kitchen.library.byID[$0.recipeId]?.nutrition?.calories }
    }
}

/// The week as small rings, and how many days in a row have food logged.
private struct WeekRow: View {
    @Binding var day: Day
    @Environment(Kitchen.self) private var kitchen
    var body: some View {
        let days = day.week(), goal = kitchen.diary.log.goals.values[.calories], streak = kitchen.diary.streak
        let eaten = Dictionary(kitchen.diary.totals(from: days[0], through: days[6]).map { ($0.day, $0.amounts[.calories] ?? 0) }, uniquingKeysWith: +)
        HStack(spacing: 0) {
            ForEach(days) { one in
                Button { day = one } label: {
                    VStack(spacing: 6) {
                        Text(one.letter).font(.footnote.weight(one == day ? .bold : .regular)).foregroundStyle(one == day ? Color.primary : Color.muted)
                        // Without a goal, a day with food shows as full.
                        Ring(share: goal == nil ? ((eaten[one] ?? 0) > 0 ? 1 : 0) : GoalBar.share(eaten[one] ?? 0, of: goal), width: 3).frame(width: 24, height: 24)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(one > .today)
                .accessibilityLabel(one.title).accessibilityValue(eaten[one].map { "\(Nutrient.calories.text($0)) calories" } ?? "Nothing logged")
                .accessibilityAddTraits(one == day ? .isSelected : [])
            }
            Divider().frame(height: 32).padding(.horizontal, 6)
            VStack(spacing: 4) {
                Image(systemName: "flame.fill").font(.title3).foregroundStyle(streak > 0 ? Color.move : Color.muted)
                Text("^[\(streak) day](inflect: true)").font(.caption.weight(.bold)).lineLimit(1).fixedSize()
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Days in a row with food logged").accessibilityValue("\(streak)")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

private struct CaloriesCard: View {
    let sum: CalorieSum, note: String?
    let open: () -> Void, setGoal: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Calories").font(.subheadline.weight(.medium))
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) { eaten; Spacer(minLength: 12); left }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) { eaten }
                            HStack(alignment: .firstTextBaseline, spacing: 5) { left }
                        }
                    }
                    GoalBar(share: GoalBar.share(sum.food, of: sum.allowed))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Opens nutrition")
            if let exercise = sum.exercise, exercise > 0 {
                Label("\(exercise.wholeText) earned from exercise", systemImage: "flame").font(.footnote).foregroundStyle(.muted)
            }
            if let note { Text(note).font(.footnote).foregroundStyle(.muted) }
            if sum.goal == nil { Button("Set a goal", action: setGoal).font(.subheadline.weight(.semibold)).buttonStyle(.borderless) }
        }
        .card()
    }
    @ViewBuilder private var eaten: some View {
        Text("\(Nutrient.calories.text(sum.food)) cal").font(.heading(.title2))
        if let allowed = sum.allowed { Text("/ \(Nutrient.calories.text(allowed))").font(.subheadline).foregroundStyle(.muted) }
    }
    @ViewBuilder private var left: some View {
        if let left = sum.left {
            Text(Nutrient.calories.text(abs(left))).font(.heading(.title3))
            Text(left < 0 ? "over" : "left").font(.subheadline).foregroundStyle(.muted)
        }
    }
}

private struct MacrosCard: View {
    let amounts: Amounts, goals: Goals
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        Button(action: open) {
            layout {
                ForEach(Nutrient.ringOrder) { nutrient in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(nutrient.name).font(.subheadline.weight(.medium)).foregroundStyle(nutrient.color)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(nutrient.text(amounts[nutrient] ?? 0)).font(.headline)
                            if let goal = goals[nutrient] { Text("/ \(goal.wholeText)").font(.footnote).foregroundStyle(.muted) }
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                        GoalBar(share: GoalBar.share(amounts[nutrient] ?? 0, of: goals[nutrient]), tint: nutrient.color)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Opens nutrition")
    }
}

/// One meal on Today: what is in it, or what is planned, and one button to log.
private struct MealCard: View {
    let meal: Meal, day: Day
    @Binding var sheet: DaySheet?
    let open: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let entries = kitchen.diary.foods(meal, on: day), planned = entries.isEmpty ? kitchen.plannedRecipe(meal, on: day) : nil
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: meal.symbol).foregroundStyle(.accent).frame(width: 26).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meal.title).font(.body.weight(.medium))
                        if let detail = detail(entries, planned) { Text(detail).font(.footnote).foregroundStyle(.muted).lineLimit(textSize.isAccessibilitySize ? nil : 2) }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Opens the diary")
            HStack(spacing: 4) {
                MealMenu(meal: meal, day: day, entries: entries, sheet: $sheet)
                if let planned { LogPlannedButton(recipe: planned, meal: meal, day: day, sheet: $sheet) }
                else { Button("Log") { sheet = .add(meal, day, nil) }.buttonStyle(.pill).accessibilityLabel("Log \(meal.title.lowercased())") }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .card(0)
    }
    private func detail(_ entries: [LogEntry], _ planned: Recipe?) -> String? {
        if let planned { return (["Planned: " + planned.title] + [planned.nutrition?.calories.map { "\(Nutrient.calories.text($0)) cal" }].compactMap(\.self)).joined(separator: ", ") }
        guard !entries.isEmpty else { return nil }
        let calories = entries.compactMap { $0.amounts[.calories] }.reduce(0, +)
        return (["\(Nutrient.calories.text(calories)) cal"] + entries.compactMap(\.food?.name)).joined(separator: ", ")
    }
}

extension Kitchen {
    /// The planned recipe for a meal, until this person has logged it.
    func plannedRecipe(_ meal: Meal, on day: Day) -> Recipe? { planned(meal, on: day).flatMap { library.byID[$0.recipeId] } }
}

/// Logs one serving of what was planned. Without calories it asks first.
struct LogPlannedButton: View {
    let recipe: Recipe, meal: Meal, day: Day
    @Binding var sheet: DaySheet?
    @Environment(Kitchen.self) private var kitchen
    var body: some View {
        Button("Log it") {
            if recipe.nutrition?.calories == nil { sheet = .planned(recipe, meal, day) }
            else { kitchen.diary.save(.food(recipe.logged(servings: 1, meal: meal)), on: day) }
        }
        .buttonStyle(.filledPill).accessibilityLabel("Log \(recipe.title), 1 serving")
    }
}

/// The ••• beside a meal.
struct MealMenu: View {
    let meal: Meal, day: Day, entries: [LogEntry]
    @Binding var sheet: DaySheet?
    @Environment(Kitchen.self) private var kitchen
    @State private var isRemoving = false

    var body: some View {
        let name = meal.title.lowercased(), before = kitchen.diary.foods(meal, on: day.adding(-1)).compactMap(\.food)
        Menu {
            Button("Copy \(day == .today ? "yesterday’s" : "the day before’s") \(name)", systemImage: "doc.on.doc") { kitchen.diary.copy(before, to: meal, on: day) }.disabled(before.isEmpty)
            Button("Copy from another day", systemImage: "calendar") { sheet = .copy(meal, day) }
            if let planned = kitchen.plannedRecipe(meal, on: day) {
                Button("Log another amount of the planned meal", systemImage: "list.bullet.clipboard") { sheet = .planned(planned, meal, day) }
            }
            if !entries.isEmpty {
                if day != .today { Button("Copy to today", systemImage: "arrow.right.doc.on.clipboard") { kitchen.diary.copy(entries.compactMap(\.food), to: meal, on: .today) } }
                Menu("Move all to", systemImage: "arrow.turn.down.right") {
                    ForEach(Meal.allCases.filter { $0 != meal }) { other in Button(other.title) { for entry in entries { kitchen.diary.move(entry, to: other, on: day) } } }
                }
                Button("Remove all", systemImage: "trash", role: .destructive) { isRemoving = true }
            }
        } label: { Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(.muted).frame(width: 40, height: 44).contentShape(.rect) }
        .accessibilityLabel("More for \(name)")
        .confirmationDialog("Remove everything from \(name)?", isPresented: $isRemoving, titleVisibility: .visible) {
            Button("Remove ^[\(entries.count) food](inflect: true)", role: .destructive) { kitchen.diary.remove(entries) }
        }
    }
}

private struct HabitCards: View {
    let totals: DayTotals
    @Binding var sheet: DaySheet?
    let openMovement: () -> Void
    @Environment(Kitchen.self) private var kitchen
    private let units = Units()

    var body: some View {
        let goals = kitchen.diary.log.goals.values, movement = kitchen.movement(on: totals.day), day = totals.day
        VStack(spacing: 8) {
            HabitCard(symbol: "drop", tint: .water, value: units.volumeText(totals.waterMilliliters), detail: goals.waterMilliliters.map { "of \(units.volumeText($0)) water" } ?? "water",
                      share: goals.waterMilliliters.map { GoalBar.share(totals.waterMilliliters, of: $0) }, open: { sheet = .drink(day) }) {
                let glass = units.glasses[0].milliliters
                Button("+ \(units.volumeText(glass))") { kitchen.diary.save(.drink(CommonDrink.water.logged(glass, countsAsWater: true)), on: day) }
                    .accessibilityLabel("Add \(units.volumeText(glass)) of water")
            }
            HabitCard(symbol: "shoeprints.fill", tint: .carbs, value: movement.steps?.wholeText ?? "–",
                      detail: movement.steps == nil ? (kitchen.health.isOn(.steps) ? "no steps found" : "steps aren’t connected") : goals.steps.map { "of \($0.wholeText) steps" } ?? "steps",
                      share: goals.steps.map { GoalBar.share(movement.steps ?? 0, of: $0) }, open: openMovement) { EmptyView() }
            HabitCard(symbol: "flame", tint: .move, value: "\(movement.minutes.wholeText) min", detail: movement.calories > 0 ? "exercise, \(movement.calories.wholeText) cal" : "exercise", share: nil, open: openMovement) {
                Button("Log") { sheet = .exercise(day) }.accessibilityLabel("Log exercise")
            }
            if !goals.hidesWeight { weight(goals.weightKilograms, day) }
        }
    }
    private func weight(_ goal: Double?, _ day: Day) -> some View {
        let known = kitchen.weights.filter { $0.day <= day }, now = known.last?.kilograms
        let toGo = goal.flatMap { goal in now.map { abs($0 - goal) } }
        return HabitCard(symbol: "scalemass", tint: .fat, value: now.map(units.weightText) ?? "–", detail: toGo.map { $0 < 0.05 ? "at your goal" : "\(units.weightText($0)) to your goal" } ?? (now == nil ? "no weight yet" : "weight"),
                         share: goal.flatMap { goal in now.map { WeightProgress.share(start: known[0].kilograms, now: $0, goal: goal) } }, open: { sheet = .weight(day) }) {
            Button("Log") { sheet = .weight(day) }.accessibilityLabel("Log weight")
        }
    }
}

private struct HabitCard<Action: View>: View {
    let symbol: String, tint: Color, value: String, detail: String, share: Double?
    let open: () -> Void
    @ViewBuilder let action: Action
    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: symbol).foregroundStyle(tint).frame(width: 26).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 7) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) { words }
                            VStack(alignment: .leading, spacing: 0) { words }
                        }
                        if let share { GoalBar(share: share, tint: tint, height: 6) }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine)
            action.buttonStyle(.pill)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .card(0)
    }
    @ViewBuilder private var words: some View {
        Text(value).font(.headline)
        Text(detail).font(.footnote).foregroundStyle(.muted)
    }
}

/// Says a new set of meals is waiting. Empty when there is none.
struct WeekReadyCard: View {
    let open: () -> Void
    @Environment(Kitchen.self) private var kitchen
    var body: some View {
        if let week = kitchen.planner.proposal(in: kitchen.library), let first = week.dinners.map(\.date).min(), let last = week.dinners.map(\.date).max() {
            Button(action: open) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Your meals are ready").font(.headline)
                        Text("^[\(week.dinners.count) meal](inflect: true), \(first == .today ? "today" : first.short) to \(last.short)").font(.footnote).foregroundStyle(.muted)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
                }
                .padding(16).background(.wash, in: .rect(cornerRadius: 16)).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

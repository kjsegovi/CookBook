import SwiftUI

/// Everything logged on a day, meal by meal.
struct DiaryPage: View {
    @Binding var day: Day
    @Binding var sheet: DaySheet?
    /// Beside Today on an opened phone, where Today already chooses the day.
    let isBeside: Bool
    @Environment(Kitchen.self) private var kitchen
    @State private var isEditing = false
    @State private var chosen: Set<UUID> = []

    var body: some View {
        let totals = DayTotals(day: day, entries: kitchen.diary.entries(on: day)), foods = totals.entries.filter { $0.food != nil }
        List {
            if isBeside {
                HStack {
                    Text("Diary").font(.heading(.title2)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Add food") { sheet = .add(.at(), day, nil) }.font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
                }
                .onPage()
            }
            Section {
                RingAndMacros(amounts: totals.amounts).listRowSeparator(.hidden)
                CalorieEquation(sum: kitchen.calorieSum(totals))
            }
            Section {
                HStack(spacing: 10) {
                    tile("Copy from", "doc.on.doc") { sheet = .copy(nil, day) }
                    tile(isEditing ? "Done" : "Edit", isEditing ? "checkmark" : "pencil") { isEditing.toggle(); chosen = [] }.disabled(foods.isEmpty)
                }
                .onPage()
            }
            ForEach(Meal.allCases) { meal in mealSection(meal, foods.filter { $0.food?.meal == meal }) }
            exercise(totals)
            drinks(totals)
            if !kitchen.diary.log.goals.values.hidesWeight { weight(totals) }
        }
        .listSectionSpacing(12)
        .contentMargins(.top, isBeside ? 0 : 8, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .refreshable { await kitchen.diary.sync() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !isBeside { ToolbarItem(placement: .principal) { header } } }
        .safeAreaInset(edge: .bottom) { if isEditing { editBar(foods) } }
        .onChange(of: day) { isEditing = false; chosen = [] }
        .onChange(of: foods.isEmpty) { _, isEmpty in if isEmpty { isEditing = false } }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button("Day before", systemImage: "chevron.left") { day = day.adding(-1) }.labelStyle(.iconOnly).frame(width: 40, height: 44)
            DayMenu(day: $day, font: .headline)
            Button("Day after", systemImage: "chevron.right") { day = day.adding(1) }.labelStyle(.iconOnly).frame(width: 40, height: 44).disabled(day >= .today)
        }
        .foregroundStyle(Color.primary)
    }
    private func tile(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.body.weight(.medium))
                Text(name).font(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(TileStyle())
    }

    private func mealSection(_ meal: Meal, _ entries: [LogEntry]) -> some View {
        Section {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(meal.title).font(.headline)
                    if !entries.isEmpty { Text(summary(entries)).font(.footnote).foregroundStyle(.muted) }
                }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                MealMenu(meal: meal, day: day, entries: entries, sheet: $sheet)
                Button("Log food") { sheet = .add(meal, day, nil) }.buttonStyle(.pill).accessibilityLabel("Log food for \(meal.title.lowercased())")
            }
            if let recipe = kitchen.plannedRecipe(meal, on: day) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.title)
                        Text(["On your plan, 1 serving", recipe.nutrition?.calories.map { "\(Nutrient.calories.text($0)) cal" }].compactMap(\.self).joined(separator: ", ")).font(.footnote).foregroundStyle(.muted)
                    }
                    Spacer(minLength: 8)
                    LogPlannedButton(recipe: recipe, meal: meal, day: day, sheet: $sheet)
                }
            }
            ForEach(entries) { entry in
                if let food = entry.food {
                    HStack(spacing: 10) {
                        if isEditing {
                            Image(systemName: chosen.contains(entry.id) ? "checkmark.circle.fill" : "circle").imageScale(.large).foregroundStyle(chosen.contains(entry.id) ? Color.accent : Color.muted).accessibilityHidden(true)
                        }
                        EntryRow(name: food.name, detail: [food.brand, food.portionText].compactMap(\.self).joined(separator: ", "), value: food.amounts[.calories].map(Nutrient.calories.text)) {
                            if isEditing { chosen.formSymmetricDifference([entry.id]) } else { sheet = .edit(entry) }
                        }
                        .accessibilityAddTraits(chosen.contains(entry.id) ? .isSelected : [])
                    }
                    .swipeActions { DeleteButton(entry: entry) }
                    .contextMenu {
                        Menu("Move to", systemImage: "arrow.turn.down.right") { ForEach(Meal.allCases.filter { $0 != meal }) { other in Button(other.title) { kitchen.diary.move(entry, to: other, on: day) } } }
                        if day != .today { Button("Copy to today", systemImage: "arrow.right.doc.on.clipboard") { kitchen.diary.copy([food], to: meal, on: .today) } }
                        DeleteButton(entry: entry)
                    }
                }
            }
        }
    }
    private func summary(_ entries: [LogEntry]) -> String {
        var amounts = Amounts()
        for entry in entries { amounts.add(entry.amounts) }
        return (["\(Nutrient.calories.text(amounts[.calories] ?? 0)) cal"] + Nutrient.ringOrder.compactMap { nutrient in amounts[nutrient].map { "\(nutrient.name.lowercased()) \(nutrient.text($0))" } }).joined(separator: ", ")
    }
    private func editBar(_ foods: [LogEntry]) -> some View {
        let entries = foods.filter { chosen.contains($0.id) }
        return HStack {
            Text(entries.isEmpty ? "Choose foods" : "\(entries.count) chosen").font(.subheadline).foregroundStyle(.muted)
            Spacer()
            Menu("Move to") { ForEach(Meal.allCases) { meal in Button(meal.title) { for entry in entries { kitchen.diary.move(entry, to: meal, on: day) }; chosen = [] } } }.buttonStyle(.pill)
            Button("Remove", role: .destructive) { kitchen.diary.remove(entries); chosen = [] }.buttonStyle(.pill)
        }
        .disabled(entries.isEmpty)
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(.card, in: .capsule).shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func exercise(_ totals: DayTotals) -> some View {
        Section {
            title("Exercise", kitchen.movement(on: day).calories, "Log") { sheet = .exercise(day) }
            ForEach(kitchen.health.workouts(on: day)) { workout in
                ExerciseRow(name: workout.name, minutes: workout.minutes, details: [workout.start.formatted(date: .omitted, time: .shortened), workout.meters.map(Units().distanceText), workout.calories.map { "\($0.wholeText) cal" }, "Apple Health"])
            }
            ForEach(totals.entries.filter { $0.exercise != nil }) { entry in
                if let exercise = entry.exercise {
                    Button { sheet = .edit(entry) } label: { ExerciseRow(name: exercise.name, minutes: exercise.minutes, details: [entry.loggedAt.formatted(date: .omitted, time: .shortened), exercise.calories.map { "\($0.wholeText) cal" }]) }
                        .buttonStyle(.plain).swipeActions { DeleteButton(entry: entry) }
                }
            }
        }
    }
    private func drinks(_ totals: DayTotals) -> some View {
        Section {
            title("Water and drinks", totals.drinkCalories, "Log") { sheet = .drink(day) }
            ForEach(totals.entries.filter { $0.drink != nil }) { entry in
                EntryRow(name: entry.drink?.name ?? "", detail: entry.loggedAt.formatted(date: .omitted, time: .shortened), value: entry.drink.map { Units().volumeText($0.milliliters) }) { sheet = .edit(entry) }
                    .swipeActions { DeleteButton(entry: entry) }
            }
        }
    }
    private func weight(_ totals: DayTotals) -> some View {
        Section {
            title("Weight", 0, "Log") { sheet = .weight(day) }
            ForEach(totals.entries.filter { $0.weight != nil }) { entry in
                EntryRow(name: "Weight", detail: nil, value: entry.weight.map { Units().weightText($0.kilograms) }) { sheet = .edit(entry) }
                    .swipeActions { DeleteButton(entry: entry) }
            }
        }
    }
    private func title(_ name: String, _ calories: Double, _ button: String, _ action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline).accessibilityAddTraits(.isHeader)
                if calories > 0 { Text("\(calories.wholeText) cal").font(.footnote).foregroundStyle(.muted) }
            }
            Spacer(minLength: 8)
            Button(button, action: action).buttonStyle(.pill).accessibilityLabel("Log \(name.lowercased())")
        }
    }
}

extension View {
    /// A list row that sits on the page instead of in a card.
    func onPage() -> some View { listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden) }
}

/// A white square button with a blue symbol and name.
struct TileStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.accent).background(.card, in: .rect(cornerRadius: 12)).contentShape(.rect)
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
    }
}

/// Goal − Food + Exercise = Left.
private struct CalorieEquation: View {
    let sum: CalorieSum
    var body: some View {
        if let goal = sum.goal, let left = sum.left {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    number(goal, "Goal"); sign("−"); number(sum.food, "Food")
                    if let exercise = sum.exercise { sign("+"); number(exercise, "Exercise") }
                    sign("="); number(left, "Left", tint: left < 0 ? .danger : .accent)
                }
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Goal", value: Nutrient.calories.text(goal))
                    LabeledContent("Food", value: "−" + Nutrient.calories.text(sum.food))
                    if let exercise = sum.exercise { LabeledContent("Exercise", value: "+" + Nutrient.calories.text(exercise)) }
                    LabeledContent("Left", value: Nutrient.calories.text(left)).fontWeight(.bold)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Goal \(Nutrient.calories.text(goal)), minus food \(Nutrient.calories.text(sum.food))" + (sum.exercise.map { ", plus exercise \(Nutrient.calories.text($0))" } ?? "") + ", leaves \(Nutrient.calories.text(left)) calories")
        }
    }
    private func number(_ amount: Double, _ name: String, tint: Color = .primary) -> some View {
        VStack(spacing: 1) {
            Text(Nutrient.calories.text(amount)).font(.headline).foregroundStyle(tint)
            Text(name).font(.caption).foregroundStyle(.muted)
        }
        .fixedSize().frame(maxWidth: .infinity)
    }
    private func sign(_ text: String) -> some View { Text(text).foregroundStyle(.muted) }
}

struct EntryRow: View {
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
                Text(value ?? "Not known").foregroundStyle(value == nil ? Color.muted : Color.primary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens it to change or remove")
    }
}

struct DeleteButton: View {
    let entry: LogEntry
    @Environment(Kitchen.self) private var kitchen
    var body: some View { Button("Remove", systemImage: "trash", role: .destructive) { kitchen.diary.remove(entry) } }
}

/// Copies meals from another day, into the same meals or into one.
struct CopyMealSheet: View {
    let into: Meal?, day: Day
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var from: Day
    @State private var chosen: Set<Meal>

    init(into: Meal?, on day: Day) {
        (self.into, self.day) = (into, day)
        _from = State(initialValue: day.adding(-1))
        _chosen = State(initialValue: into.map { [$0] } ?? Set(Meal.allCases))
    }
    var body: some View {
        let meals = Meal.allCases.filter { !kitchen.diary.foods($0, on: from).isEmpty }, copied = meals.filter(chosen.contains)
        LogSheet(title: into.map { "Copy to \($0.title.lowercased())" } ?? "Copy from") {
            Section { DayPicker(day: $from) }
            if meals.isEmpty { Text("No food logged on this day.").foregroundStyle(.muted) }
            Section {
                ForEach(meals) { meal in
                    let foods = kitchen.diary.foods(meal, on: from).compactMap(\.food), isOn = chosen.contains(meal)
                    Button { chosen.formSymmetricDifference([meal]) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle").imageScale(.large).foregroundStyle(isOn ? Color.accent : Color.muted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(meal.title), \(foods.compactMap { $0.amounts[.calories] }.reduce(0, +).wholeText) cal")
                                Text(foods.map(\.name).joined(separator: ", ")).font(.footnote).foregroundStyle(.muted)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            Button("Copy to \(day == .today ? "today" : day.title)") {
                for meal in copied { kitchen.diary.copy(kitchen.diary.foods(meal, on: from).compactMap(\.food), to: into ?? meal, on: day) }
                dismiss()
            }
            .wideAction().disabled(copied.isEmpty)
        }
    }
}

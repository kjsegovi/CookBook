import SwiftUI

/// A few questions, one page at a time, that end in daily goals and a first set of meals.
struct QuizScreen: View {
    private enum Step: Int, CaseIterable { case aim, body, activity, pace, meals, result }
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.aim
    @State private var quiz = GoalQuiz()
    @State private var choices = PlanChoices()
    @State private var remindsWeek = WeekReminder.isOn
    /// True for someone who only wants meals, without goals.
    @State private var skipsNumbers = false
    @State private var goals = Goals()
    @State private var notes: [String] = []
    @State private var hasGoals = false
    @State private var hasLoaded = false
    private let units = Units()

    private var steps: [Step] { Step.allCases.filter { step in skipsNumbers ? [.aim, .meals].contains(step) : step != .pace || quiz.aim != .keep } }
    private var isLast: Bool { step == steps.last }
    private var canGoOn: Bool {
        switch step {
        case .body: quiz.isComplete
        case .meals: !choices.slots.isEmpty
        default: true
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                ProgressView(value: Double((steps.firstIndex(of: step) ?? 0) + 1), total: Double(steps.count))
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    .accessibilityLabel("Step \((steps.firstIndex(of: step) ?? 0) + 1) of \(steps.count)")
                switch step {
                case .aim: aim
                case .body: BodyQuestions(quiz: $quiz)
                case .activity: activity
                case .pace: pace
                case .meals: MealChoicesFields(choices: $choices, remindsWeek: $remindsWeek)
                case .result: result
                }
                Button(isLast ? "Save and plan my meals" : "Next", action: next).wideAction().disabled(!canGoOn)
            }
            .id(step)
            .contentMargins(.top, 0, for: .scrollContent)
            .listSectionSpacing(.compact)
            .scrollDismissesKeyboard(.immediately)
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .aim { Button("Close", systemImage: "xmark") { dismiss() } }
                    else { Button("Back", systemImage: "chevron.left", action: back) }
                }
            }
        }
        .interactiveDismissDisabled(step != .aim)
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            quiz = kitchen.planner.saved.quiz ?? GoalQuiz()
            choices = kitchen.planner.saved.choices ?? PlanChoices()
            // The newest weight in the log saves some typing.
            if let latest = kitchen.diary.weights.last { quiz.kilograms = latest.kilograms }
        }
    }
    private var title: String {
        switch step {
        case .aim: "Your goal"
        case .body: "About you"
        case .activity: "Your days"
        case .pace: "Your pace"
        case .meals: "Your meals"
        case .result: "Your daily goals"
        }
    }

    @ViewBuilder private var aim: some View {
        Section("What would you like to do?") {
            ForEach(GoalQuiz.Aim.allCases) { aim in Choice(name: aim.name, isOn: quiz.aim == aim && !skipsNumbers) { (quiz.aim, skipsNumbers) = (aim, false) } }
            Choice(name: "Just plan meals", detail: "No calorie or weight goals", isOn: skipsNumbers) { skipsNumbers = true }
        }
        Section {} footer: { Text("Your answers stay on this phone. Only the goals you save go to your account, and only you see them.") }
    }
    private var activity: some View {
        Section { ForEach(GoalQuiz.Activity.allCases) { one in Choice(name: one.name, detail: one.detail, isOn: quiz.activity == one) { quiz.activity = one } } } header: { Text("How active is a usual week?") } footer: { Text("If you’re between two, choose the lower one.") }
    }
    private var pace: some View {
        Section {
            ForEach(GoalQuiz.Pace.allCases) { one in Choice(name: one.name, detail: "About \(Units().weightText(one.kilograms(quiz.aim))) a week", isOn: quiz.pace == one) { quiz.pace = one } }
        } header: { Text("How fast?") } footer: { Text("Slower is easier to keep up. Weight goes up and down from day to day, so look at the weeks.") }
    }
    @ViewBuilder private var result: some View {
        if !notes.isEmpty { Section { ForEach(notes, id: \.self) { Label($0, systemImage: "info.circle").font(.callout) } } }
        if hasGoals {
            Section {
                field(.calories)
                ForEach(Nutrient.macros) { field($0) }
                NavigationLink("Vitamins, minerals and more") { MoreGoalsForm(goals: $goals) }
            } header: { Text("Each day") } footer: {
                Text("Worked out with a common formula (Mifflin-St Jeor) and the recommended daily amounts for adults. It’s a starting point, not medical advice. Change any number you like.")
            }
            Section {
                NumberField("Water", value: Binding(get: { goals.waterMilliliters.map { units.volume($0).rounded() } }, set: { goals.waterMilliliters = $0.map(units.milliliters) }), unit: units.volumeName)
            } footer: { Text("A usual amount for adults from all drinks, not only water. You may need more in the heat or when you exercise. If a doctor limits what you drink, use their number.") }
        }
    }
    private func field(_ nutrient: Nutrient) -> some View {
        NumberField(nutrient.name, value: Binding(get: { goals[nutrient] }, set: { goals[nutrient] = $0 }), unit: nutrient.unit)
    }

    private func back() { if let index = steps.firstIndex(of: step), index > 0 { step = steps[index - 1] } }
    private func next() {
        guard !isLast else { return finish() }
        guard let index = steps.firstIndex(of: step) else { return }
        step = steps[index + 1]
        if step == .result {
            let result = quiz.result(keeping: kitchen.diary.log.goals.values)
            (goals, notes, hasGoals) = (result.goals ?? Goals(), result.notes, result.goals != nil)
        }
    }
    private func finish() {
        if hasGoals, !skipsNumbers { kitchen.diary.save(goals) }
        kitchen.planner.save(choices, quiz: skipsNumbers ? nil : quiz)
        let kitchen = kitchen, choices = choices, reminds = remindsWeek
        Task {
            if reminds || WeekReminder.isOn { _ = await WeekReminder.turn(on: reminds, firstWeekday: choices.firstWeekday) }
            await kitchen.planner.prepareNow(goals: kitchen.diary.log.goals.values)
        }
        dismiss()
    }
}

private struct Choice: View {
    let name: String
    var detail: String?
    let isOn: Bool, choose: () -> Void
    var body: some View {
        Button(action: choose) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(.muted) }
                }
                Spacer(minLength: 8)
                if isOn { Image(systemName: "checkmark").foregroundStyle(.accent).accessibilityHidden(true) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct BodyQuestions: View {
    @Binding var quiz: GoalQuiz
    @State private var feet: Double?
    @State private var inches: Double?
    private let units = Units()

    init(quiz: Binding<GoalQuiz>) {
        _quiz = quiz
        guard let centimeters = quiz.wrappedValue.centimeters else { return }
        let total = (centimeters / 2.54 * 10).rounded() / 10, whole = (total / 12).rounded(.down)
        _feet = State(initialValue: whole)
        _inches = State(initialValue: ((total - whole * 12) * 10).rounded() / 10)
    }
    var body: some View {
        Section {
            NumberField("Age", value: $quiz.age)
            if units.isUS {
                NumberField("Height", value: $feet, unit: "ft")
                NumberField("and", value: $inches, unit: "in")
            } else { NumberField("Height", value: $quiz.centimeters, unit: "cm") }
            NumberField("Weight", value: weight(\.kilograms), unit: units.weightName)
            if quiz.aim != .keep { NumberField("Goal weight", value: weight(\.goalKilograms), unit: units.weightName) }
        }
        .onChange(of: feet, setHeight)
        .onChange(of: inches, setHeight)
        Section {
            Picker("Formula", selection: $quiz.formula) { ForEach(GoalQuiz.Formula.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
            if quiz.formula != .male { Toggle("Pregnant or breastfeeding", isOn: $quiz.isPregnantOrNursing) }
        } header: { Text("Which numbers fit your body?") } footer: { Text("The formula and the vitamin tables were made for female and male bodies. “In between” takes the middle.") }
        .onChange(of: quiz.formula) { if quiz.formula == .male { quiz.isPregnantOrNursing = false } }
    }
    /// Feet and inches as typed. The answer is kept in centimeters.
    private func setHeight() {
        guard units.isUS, let feet else { if units.isUS { quiz.centimeters = nil }; return }
        quiz.centimeters = (feet * 12 + (inches ?? 0)) * 2.54
    }
    private func weight(_ key: WritableKeyPath<GoalQuiz, Double?>) -> Binding<Double?> {
        Binding(get: { quiz[keyPath: key].map { (units.weight($0) * 10).rounded() / 10 } }, set: { quiz[keyPath: key] = $0.map(units.kilograms) })
    }
}

/// Which meals to plan, for how many, and what to leave out.
struct MealChoicesFields: View {
    @Binding var choices: PlanChoices
    @Binding var remindsWeek: Bool
    @State private var other = ""

    var body: some View {
        Section("Plan these meals") {
            ForEach(PlanChoices.slotNames, id: \.self) { slot in Toggle(slot, isOn: contains(slot, \.slots, order: PlanChoices.slotNames)) }
        }
        Section {
            Stepper("For \(choices.servings.formatted()) \(choices.servings == 1 ? "person" : "people")", value: $choices.servings, in: 1...12)
            Picker("My week starts on", selection: $choices.firstWeekday) { ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) } }
            Toggle("Make a new set each week", isOn: $choices.makesWeeks)
            if choices.makesWeeks { Toggle("Remind me when it’s ready", isOn: $remindsWeek) }
        } footer: { Text("A new set is ready two days before your week starts. Nothing joins the shared plan until you say so.") }
        Section {
            TextField("Thai, spicy, one-pan, lots of vegetables", text: $choices.tastes, axis: .vertical).lineLimit(1...4)
        } header: { Text("What do you like?") } footer: { Text("Foods, cuisines or ways of cooking. Claude also looks at the recipes you like best.") }
        Section {
            Stepper(choices.newRecipes == 0 ? "Only saved recipes" : "^[\(choices.newRecipes) new recipe](inflect: true) in each set", value: $choices.newRecipes, in: 0...7)
        } footer: { Text("Claude looks for them on any recipe site and on YouTube. Each search uses some of your Claude API credit.") }
        Section {
            ForEach(PlanChoices.commonFoods, id: \.self) { food in Toggle(Self.name(food), isOn: contains(food, \.avoid, order: PlanChoices.commonFoods)) }
            TextField("Others, like mushrooms, cilantro", text: $other).textInputAutocapitalization(.never)
        } header: { Text("Leave out") } footer: { Text("This goes by the names of ingredients. If you have an allergy, always check the recipe and the package yourself.") }
        .onAppear { other = choices.avoid.filter { !PlanChoices.commonFoods.contains($0) }.joined(separator: ", ") }
        .onChange(of: other) {
            let typed = other.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
            choices.avoid = choices.avoid.filter(PlanChoices.commonFoods.contains) + typed.filter { !PlanChoices.commonFoods.contains($0) }
        }
    }
    static func name(_ food: String) -> String { switch food { case "vegetarian": "Meat and fish (vegetarian)"; case "vegan": "All animal foods (vegan)"; default: food.capitalized } }
    private func contains(_ name: String, _ list: WritableKeyPath<PlanChoices, [String]>, order: [String]) -> Binding<Bool> {
        Binding(get: { choices[keyPath: list].contains(name) }, set: { on in
            var names = choices[keyPath: list].filter { $0 != name }
            if on { names.append(name) }
            choices[keyPath: list] = order.filter(names.contains) + names.filter { !order.contains($0) }
        })
    }
}

/// The same choices, after the quiz.
struct PlanChoicesScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var choices = PlanChoices()
    @State private var remindsWeek = WeekReminder.isOn

    var body: some View {
        NavigationStack {
            Form { MealChoicesFields(choices: $choices, remindsWeek: $remindsWeek) }
                .scrollContentBackground(.hidden)
                .background(.paper)
                .navigationTitle("How meals are planned")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(choices.slots.isEmpty) }
                }
        }
        .onAppear { choices = kitchen.planner.saved.choices ?? PlanChoices() }
    }
    private func save() {
        kitchen.planner.save(choices)
        let kitchen = kitchen, choices = choices, reminds = remindsWeek && choices.makesWeeks
        Task {
            if reminds || WeekReminder.isOn { _ = await WeekReminder.turn(on: reminds, firstWeekday: choices.firstWeekday) }
            await kitchen.planWeek()
        }
        dismiss()
    }
}

import SwiftUI

struct GoalsScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var calories: Double?
    @State private var caloriesAtMost: Double?
    @State private var remindsWater = WaterReminder.isOn
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?
    @State private var water: Double?
    @State private var weight: Double?
    @State private var steps: Double?
    @State private var showsWeight = true
    @State private var countsExercise = false
    @State private var isAskingToSignOut = false
    @State private var isAsking = false
    /// Goals edited on their own page. The fields here are put on top when saving.
    @State private var more = Goals()
    @State private var hasLoaded = false
    private let units = Units()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(kitchen.planner.saved.quiz == nil ? "Work out my goals" : "Work out my goals again", systemImage: "list.bullet.clipboard") { isAsking = true }
                } footer: { Text("A few questions set your calories, macros, vitamins, minerals and water, and how your meals are planned.") }
                Section {
                    NumberField("Calories", value: $calories)
                    if calories != nil { NumberField("Up to (optional)", value: $caloriesAtMost) }
                    NumberField("Protein", value: $protein, unit: "g")
                    NumberField("Carbs", value: $carbs, unit: "g")
                    NumberField("Fat", value: $fat, unit: "g")
                    NavigationLink("Vitamins, minerals and more") { MoreGoalsForm(goals: $more) }
                    NumberField("Water", value: $water, unit: units.volumeName)
                    NumberField("Steps", value: $steps)
                    if showsWeight { NumberField("Weight", value: $weight, unit: units.weightName) }
                    Toggle("Show weight", isOn: $showsWeight)
                } header: { Text("My goals") } footer: { Text("Every goal is optional, for each day. If you’re not sure what suits you, a doctor or dietitian can help you choose.") }
                Section {
                    Toggle("Add exercise to calories left", isOn: $countsExercise)
                } footer: { Text(countsExercise ? "The calories you burn are added to that day’s calories." : "Off, so a workout doesn’t change the calories you have left.") }
                Section {
                    Toggle("Remind me to drink water", isOn: $remindsWater)
                } footer: { Text("A quiet note now and then between 10 and 7, only when you haven’t logged a drink for a while and your water goal isn’t met.") }
                Section { NavigationLink { AppleHealthScreen() } label: { Label("Apple Health", systemImage: "heart") } } footer: { Text("Steps, workouts and weight can come in, and what you log can go out.") }
                Section("Shared at home") {
                    Label("Recipes and their calories", systemImage: "book")
                    Label("Week plan, pantry and groceries", systemImage: "calendar")
                }
                Section("Only you see") {
                    Label("Food, drinks and water", systemImage: "lock")
                    Label("Exercise, weight and goals", systemImage: "lock")
                }
                Section {
                    if kitchen.claude.access?.movement == true { Label("Weight read from Apple Health", systemImage: "iphone") }
                    else { Label("Steps, workouts and weight read from Apple Health", systemImage: "iphone") }
                    Label("Photos of your meals", systemImage: "camera")
                } header: { Text("Never leaves this phone") } footer: {
                    if kitchen.claude.access?.movement == true { Text("Steps and workouts are copied to your account while you let Claude see them.") }
                }
                Section {
                    NavigationLink { ClaudeScreen() } label: { Label("Claude", systemImage: "bubble.left.and.text.bubble.right") }
                } footer: { Text("Choose what Claude can use, and undo what it changed.") }
                Section {
                    Link("USDA FoodData Central", destination: URL(string: "https://fdc.nal.usda.gov/")!)
                    Link("Open Food Facts", destination: URL(string: "https://world.openfoodfacts.org/")!)
                } header: { Text("Where food facts come from") } footer: {
                    Text("A lookup sends only the words or barcode you’re looking for. If you ask Claude about a food, it gets your description and nothing else. When Claude looks for new recipes, for each week’s set or because you ask, it gets what a meal should hold, foods you leave out, what you like, what you type and a few recipe titles. Open Food Facts data is available under the Open Database License.")
                }
                Section { Link("Privacy", destination: Backend.website.appending(path: "privacy.html")) }
                Section {
                    Button("Sign out", role: .destructive) { isAskingToSignOut = true }
                } footer: { Text("Signed in as \(kitchen.email)") }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("Goals and privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
            .confirmsSignOut($isAskingToSignOut)
        }
        .sheet(isPresented: $isAsking, onDismiss: load) { QuizScreen() }
        .onAppear { if !hasLoaded { load() } }
        .onChange(of: remindsWater) { _, on in
            guard on != WaterReminder.isOn else { return }
            Task { remindsWater = await WaterReminder.turn(on: on, log: kitchen.diary.log) }
        }
    }

    private func load() {
        let goals = kitchen.diary.log.goals.values
        (more, hasLoaded) = (goals, true)
        (calories, protein, carbs, fat) = (goals[.calories], goals[.protein], goals[.carbs], goals[.fat])
        caloriesAtMost = goals.caloriesAtMost
        water = goals.waterMilliliters.map { units.volume($0).rounded() }
        weight = goals.weightKilograms.map { (units.weight($0) * 10).rounded() / 10 }
        showsWeight = !goals.hidesWeight
        steps = goals.steps
        countsExercise = goals.countsExercise
    }
    private func save() {
        var goals = kitchen.diary.log.goals.values
        goals[.calories] = calories
        goals.caloriesAtMost = calories == nil ? nil : caloriesAtMost
        goals[.protein] = protein
        goals[.carbs] = carbs
        goals[.fat] = fat
        for nutrient in MoreGoalsForm.all { goals[nutrient] = more[nutrient] }
        goals.waterMilliliters = water.map(units.milliliters)
        goals.weightKilograms = weight.map(units.kilograms)
        goals.hidesWeight = !showsWeight
        goals.steps = steps
        goals.countsExercise = countsExercise
        kitchen.diary.save(goals)
        dismiss()
    }
}

/// The goals few people change by hand.
struct MoreGoalsForm: View {
    @Binding var goals: Goals
    static let limits: [Nutrient] = [.saturatedFat, .sodium]
    static let all = [.fiber] + limits + Nutrient.vitaminsAndMinerals

    var body: some View {
        Form {
            Section { field(.fiber); ForEach(Nutrient.vitaminsAndMinerals, content: field) } header: { Text("Reach each day") } footer: {
                Text("Many packages and recipes don’t list every vitamin, so a day can look lower than it was. Averages over a week tell you more.")
            }
            Section("Stay under") { ForEach(Self.limits, content: field) }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Vitamins, minerals and more")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func field(_ nutrient: Nutrient) -> some View {
        NumberField(nutrient.name, value: Binding(get: { goals[nutrient] }, set: { goals[nutrient] = $0 }), unit: nutrient.unit)
    }
}

extension View {
    func confirmsSignOut(_ isAsking: Binding<Bool>) -> some View { modifier(SignOutQuestion(isAsking: isAsking)) }
}
private struct SignOutQuestion: ViewModifier {
    @Binding var isAsking: Bool
    @Environment(Kitchen.self) private var kitchen
    private var message: String {
        let unsent = kitchen.diary.log.unsentCount
        let warning = unsent > 0 ? " Some of what you logged is only on this phone and would be lost. Connect to the internet first to keep it." : ""
        return "You’re signed in as \(kitchen.email). Recipes and your log are removed from this phone, and stay in your account." + warning
    }
    func body(content: Content) -> some View {
        content.confirmationDialog("Sign out of HealthyTracking?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await kitchen.signOut() } }
        } message: { Text(message) }
        // A last try while the question is up. The message changes once everything is sent.
        .onChange(of: isAsking) { if isAsking { Task { await kitchen.diary.sync() } } }
    }
}

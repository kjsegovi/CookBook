import SwiftUI

struct GoalsScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var calories: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?
    @State private var water: Double?
    @State private var weight: Double?
    @State private var showsWeight = true
    @State private var isAskingToSignOut = false
    private let units = Units()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NumberField("Calories", value: $calories)
                    NumberField("Protein", value: $protein, unit: "g")
                    NumberField("Carbs", value: $carbs, unit: "g")
                    NumberField("Fat", value: $fat, unit: "g")
                    NumberField("Water", value: $water, unit: units.volumeName)
                    if showsWeight { NumberField("Weight", value: $weight, unit: units.weightName) }
                    Toggle("Show weight", isOn: $showsWeight)
                } header: { Text("My goals") } footer: { Text("Every goal is optional, for each day. If you’re not sure what suits you, a doctor or dietitian can help you choose.") }
                Section("Shared at home") {
                    Label("Recipes and their calories", systemImage: "book")
                    Label("Week plan, pantry and groceries", systemImage: "calendar")
                }
                Section("Only you see") {
                    Label("Food, drinks and water", systemImage: "lock")
                    Label("Weight and goals", systemImage: "lock")
                }
                Section {
                    Link("USDA FoodData Central", destination: URL(string: "https://fdc.nal.usda.gov/")!)
                    Link("Open Food Facts", destination: URL(string: "https://world.openfoodfacts.org/")!)
                } header: { Text("Where food facts come from") } footer: {
                    Text("A lookup sends only the words or barcode you’re looking for. Open Food Facts data is available under the Open Database License.")
                }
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
        .onAppear(perform: load)
    }

    private func load() {
        let goals = kitchen.diary.log.goals.values
        (calories, protein, carbs, fat) = (goals[.calories], goals[.protein], goals[.carbs], goals[.fat])
        water = goals.waterMilliliters.map { units.volume($0).rounded() }
        weight = goals.weightKilograms.map { (units.weight($0) * 10).rounded() / 10 }
        showsWeight = !goals.hidesWeight
    }
    private func save() {
        var goals = kitchen.diary.log.goals.values
        goals[.calories] = calories
        goals[.protein] = protein
        goals[.carbs] = carbs
        goals[.fat] = fat
        goals.waterMilliliters = water.map(units.milliliters)
        goals.weightKilograms = weight.map(units.kilograms)
        goals.hidesWeight = !showsWeight
        kitchen.diary.save(goals)
        dismiss()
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

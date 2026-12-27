import SwiftUI

/// Logs this person's own portion of a shared recipe.
struct LogRecipeScreen: View {
    let recipe: Recipe, day: Day
    @State var meal: Meal
    let done: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var servings: Double? = 1

    /// The newest copy, so calories worked out a moment ago show here.
    private var current: Recipe { kitchen.library.byID[recipe.id] ?? recipe }
    private var logged: LoggedFood { current.logged(servings: servings ?? 0, meal: meal) }

    var body: some View {
        Form {
            Section {
                Text(current.title).font(.heading(.title2)).accessibilityAddTraits(.isHeader)
                if current.nutrition?.calories == nil {
                    Text("This recipe has no calories yet.").foregroundStyle(.muted)
                } else { AmountSummary(amounts: logged.amounts).padding(.vertical, 4) }
                NavigationLink(current.nutrition?.calories == nil ? "Work out the calories" : "Check the calories") { EstimateScreen(recipe: current) }
            } footer: {
                if current.nutrition?.estimated == true { Text("Estimated from the ingredients, not from the original recipe.") }
            }
            Section {
                NumberField("Servings", value: $servings)
                MealPicker(meal: $meal)
            } footer: { Text("The recipe makes \(current.servings.servingsText). Everyone logs their own portion.") }
            Button(current.nutrition?.calories == nil ? "Add without calories" : "Add to \(meal.rawValue)") {
                kitchen.diary.save(.food(logged), on: day)
                done()
            }
            .wideAction()
            .disabled((servings ?? 0) <= 0)
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Log my portion")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Shows how each ingredient was counted, and lets the person fix it before it is saved to the recipe.
struct EstimateScreen: View {
    let recipe: Recipe
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var estimate: RecipeEstimate?
    @State private var problem: String?
    @State private var isSaving = false
    @State private var attempt = 0

    var body: some View {
        List {
            if let estimate {
                Section {
                    AmountSummary(amounts: estimate.perServing(recipe.servings)).padding(.vertical, 4)
                } header: { Text("Each of \(recipe.servings.servingsText)") } footer: {
                    Text("Counted \(estimate.countedLines) of \(estimate.lines.count) ingredients. Check the amounts, they matter most.")
                }
                Section("Ingredients") {
                    ForEach(recipe.ingredients) { ingredient in
                        if let index = estimate.lines.firstIndex(where: { $0.id == ingredient.id }) {
                            EstimateRow(ingredient: ingredient, line: Binding(get: { self.estimate?.lines[index] ?? estimate.lines[index] }, set: { self.estimate?.lines[index] = $0 }))
                        }
                    }
                }
                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
                Section {
                    Button("Save to the recipe", action: save).wideAction().disabled(isSaving || estimate.countedLines == 0)
                } footer: { Text("Everyone who shares your cookbook sees a recipe’s calories. What you log stays private.") }
            }
        }
        .overlay {
            if estimate == nil {
                if let problem {
                    ContentUnavailableView { Label("No estimate yet", systemImage: "wifi.slash") } description: { Text(problem) } actions: { Button("Try again") { attempt += 1 } }
                } else { ProgressView("Looking up the ingredients…") }
            }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Recipe calories")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard estimate == nil else { return }
            problem = nil
            do { estimate = try await kitchen.server.estimate(recipe: recipe.id) }
            catch { if !Task.isCancelled { problem = (error as? ServerError)?.message ?? ServerError.offline.message } }
        }
    }
    private func save() {
        guard let estimate else { return }
        isSaving = true
        problem = nil
        Task {
            do {
                try await kitchen.save(estimate.nutrition(servings: recipe.servings, keeping: recipe.nutrition), recipe: recipe.id, updatedAt: estimate.updatedAt)
                dismiss()
            } catch { problem = (error as? ServerError)?.message ?? ServerError.offline.message }
            isSaving = false
        }
    }
}

private struct EstimateRow: View {
    let ingredient: Recipe.Ingredient
    @Binding var line: RecipeEstimate.Line

    private var asWritten: String {
        ingredient.raw.isEmpty ? [ingredient.amountText(servings: 1, original: 1), ingredient.name].compactMap(\.self).joined(separator: " ") : ingredient.raw
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(asWritten)
            if let food = line.food {
                Picker("Counted as", selection: Binding(get: { food.id }, set: { id in line.food = line.choices.first { $0.id == id } ?? line.food })) {
                    ForEach(line.choices) { Text($0.name).tag($0.id) }
                }
                .font(.subheadline)
                NumberField("Weight", value: $line.grams, unit: food.basis.rawValue).font(.subheadline)
                if let calories = line.amounts?[.calories] {
                    Text("\(Nutrient.calories.text(calories)) calories in the whole recipe").font(.footnote).foregroundStyle(.muted)
                } else {
                    Text(line.status == .noAmount ? "No amount in the recipe, so it isn’t counted. Add a weight to count it." : "The weight isn’t clear from the recipe. Add it to count this.").font(.footnote).foregroundStyle(.muted)
                }
            } else {
                Text("No matching food found, so it isn’t counted.").font(.footnote).foregroundStyle(.muted)
            }
        }
        .padding(.vertical, 4)
    }
}

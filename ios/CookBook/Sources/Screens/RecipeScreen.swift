import SwiftUI

struct RecipeScreen: View {
    let recipe: Recipe
    let open: (String) -> Void
    let cook: (Double) -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var servings: Double
    @State private var photo: String?
    @State private var isLogging = false

    init(recipe: Recipe, open: @escaping (String) -> Void, cook: @escaping (Double) -> Void) {
        (self.recipe, self.open, self.cook) = (recipe, open, cook)
        _servings = State(initialValue: recipe.servings)
        _photo = State(initialValue: recipe.images.first)
    }

    var body: some View {
        // A recipe Claude suggested can be read before it's saved. The rest needs the cookbook.
        let isSaved = kitchen.library.byID[recipe.id] != nil
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !recipe.images.isEmpty { RecipePhotos(photos: recipe.images, selected: $photo) }
                RecipeIntro(recipe: recipe)
                if isSaved {
                    Button { isLogging = true } label: {
                        Label(recipe.nutrition?.calories.map { "Log my portion, \(Nutrient.calories.text($0)) calories a serving" } ?? "Log my portion", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent).tint(.action)
                } else { Text("Not saved yet. It joins your cookbook when you use the plan.").font(.callout).foregroundStyle(.muted) }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Ingredients").font(.heading(.title2))
                    ServingsStepper(servings: $servings, original: recipe.servings)
                    IngredientList(ingredients: recipe.ingredients, servings: servings, original: recipe.servings)
                }
                StepList(steps: recipe.steps)
                if !recipe.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Your kitchen notes").font(.heading(.title2))
                        Text(recipe.notes).textSelection(.enabled)
                    }
                }
                if let nutrition = recipe.nutrition { NutritionFacts(nutrition: nutrition) }
                if isSaved { NavigationLink(recipe.nutrition?.calories == nil ? "Work out the calories" : "Check the calories") { EstimateScreen(recipe: recipe) } }
                RelatedRecipes(recipes: recipe.related.compactMap { kitchen.library.byID[$0] }.map { ($0.id, $0.title) }, open: open)
                CookingHistory(batches: kitchen.library.history(of: recipe.id))
            }
            .frame(maxWidth: 700, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(.paper)
        .navigationTitle(recipe.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isLogging) {
            NavigationStack {
                LogRecipeScreen(recipe: recipe, day: .today, meal: .at(), done: { isLogging = false })
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { isLogging = false } } }
            }
        }
        .toolbar {
            if isSaved, !recipe.steps.isEmpty {
                ToolbarItem(placement: .primaryAction) { Button("Cook", systemImage: "frying.pan") { cook(servings) } }
            }
        }
    }
}

private struct RecipePhotos: View {
    let photos: [String]
    @Binding var selected: String?

    var body: some View {
        VStack(spacing: 10) {
            PhotoView(reference: selected, variant: .full).containerRelativeFrame(.vertical) { height, _ in min(height * 0.45, 360) }.clipShape(.rect(cornerRadius: 14))
            if photos.count > 1 {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(photos.enumerated()), id: \.element) { index, photo in
                            Button { selected = photo } label: {
                                PhotoView(reference: photo).frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 10))
                                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.accent, lineWidth: photo == selected ? 3 : 0) }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Photo \(index + 1)")
                            .accessibilityAddTraits(photo == selected ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}

private struct RecipeIntro: View {
    let recipe: Recipe

    private var times: String {
        [recipe.prepMinutes > 0 ? "Prep \(recipe.prepMinutes.minutesText)" : nil,
         recipe.cookMinutes > 0 ? "Cook \(recipe.cookMinutes.minutesText)" : nil].compactMap(\.self).joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(recipe.title).font(.heading(.largeTitle)).accessibilityAddTraits(.isHeader)
            Stars(rating: recipe.rating)
            Text((recipe.categories + (recipe.wantToTry ? ["Want to try"] : [])).joined(separator: " · ")).font(.subheadline).foregroundStyle(.accent)
            if !recipe.description.isEmpty { Text(recipe.description).foregroundStyle(.muted) }
            if !times.isEmpty { Label(times, systemImage: "clock").font(.subheadline) }
            if let link = recipe.sourceLink {
                Link(destination: link) { Label(recipe.author.isEmpty ? "Original recipe" : "Recipe from \(recipe.author)", systemImage: "arrow.up.right") }.font(.subheadline)
            }
            if !recipe.tags.isEmpty { Text(recipe.tags.joined(separator: ", ")).font(.footnote).foregroundStyle(.muted) }
        }
    }
}

private struct ServingsStepper: View {
    @Binding var servings: Double
    let original: Double

    var body: some View {
        Stepper(value: $servings, in: min(1, original)...max(100, original), step: 1) {
            VStack(alignment: .leading) {
                Text(servings.servingsText)
                if servings != original {
                    Button("Back to \(original.servingsText)") { servings = original }.font(.footnote)
                }
            }
        }
    }
}

/// Ingredients with their group headings. Lines can be crossed off when `crossed` is given.
struct IngredientList: View {
    let ingredients: [Recipe.Ingredient]
    let servings: Double, original: Double
    var crossed: Binding<Set<String>>?

    private struct Line: Identifiable { let ingredient: Recipe.Ingredient, heading: String?; var id: String { ingredient.id } }
    private var lines: [Line] {
        ingredients.indices.map { index in
            let group = ingredients[index].group
            let isNew = !group.isEmpty && (index == 0 || ingredients[index - 1].group != group)
            return Line(ingredient: ingredients[index], heading: isNew ? group : nil)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 12) {
                    if let heading = line.heading { Text(heading).font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader) }
                    if let crossed {
                        let isCrossed = crossed.wrappedValue.contains(line.id)
                        Button { crossed.wrappedValue.formSymmetricDifference([line.id]) } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: isCrossed ? "checkmark.circle.fill" : "circle").foregroundStyle(.accent)
                                IngredientText(ingredient: line.ingredient, servings: servings, original: original).strikethrough(isCrossed).opacity(isCrossed ? 0.5 : 1)
                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isCrossed ? .isSelected : [])
                    } else {
                        IngredientText(ingredient: line.ingredient, servings: servings, original: original)
                    }
                }
            }
        }
    }
}

private struct IngredientText: View {
    let ingredient: Recipe.Ingredient
    let servings: Double, original: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let amount = ingredient.amountText(servings: servings, original: original) {
                Text("\(Text(amount).bold()) \(ingredient.name)")
            } else {
                Text(ingredient.name)
                // The original wording, when the amount couldn't be read as a number.
                if !ingredient.raw.isEmpty, ingredient.raw != ingredient.name { Text(ingredient.raw).font(.footnote).foregroundStyle(.muted) }
            }
            if !ingredient.note.isEmpty { Text(ingredient.note).font(.footnote).foregroundStyle(.muted) }
        }
    }
}

private struct StepList: View {
    let steps: [String]
    var body: some View {
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text("Let’s make it").font(.heading(.title2))
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").font(.heading(.title3)).foregroundStyle(.accent)
                        Text(step)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct NutritionFacts: View {
    let nutrition: Recipe.Nutrition
    private var rows: [(name: String, value: String)] {
        let all: [(String, Double?, String)] = [
            ("Calories", nutrition.calories, ""), ("Protein", nutrition.protein, " g"), ("Carbs", nutrition.carbs, " g"), ("Fat", nutrition.fat, " g"),
            ("Fiber", nutrition.fiber, " g"), ("Sugar", nutrition.sugar, " g"), ("Sodium", nutrition.sodium, " mg"),
        ]
        return all.compactMap { name, value, unit in value.map { (name, $0.formatted(.number.precision(.fractionLength(0...1))) + unit) } }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nutrition").font(.heading(.title2))
            Text("Per serving" + (nutrition.servingSize.map { $0.isEmpty ? "" : " (\($0))" } ?? "")).font(.footnote).foregroundStyle(.muted)
            ForEach(rows, id: \.name) { LabeledContent($0.name, value: $0.value) }
            if let text = nutrition.text, !text.isEmpty { Text(text).font(.footnote).foregroundStyle(.muted) }
            if nutrition.estimated == true { Text("Estimated, not from the original recipe.").font(.footnote).foregroundStyle(.muted) }
        }
    }
}

private struct RelatedRecipes: View {
    let recipes: [(id: String, title: String)]
    let open: (String) -> Void
    var body: some View {
        if !recipes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Goes well with").font(.heading(.title2))
                ForEach(recipes, id: \.id) { recipe in Button(recipe.title) { open(recipe.id) } }
            }
        }
    }
}

private struct CookingHistory: View {
    let batches: [CookedBatch]
    var body: some View {
        if !batches.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cooking history").font(.heading(.title2))
                ForEach(batches) { batch in
                    // The date part as the website shows it, so the day doesn't shift with the time zone.
                    let day = (try? Date(String(batch.preparedAt.prefix(10)), strategy: .iso8601.year().month().day()))?
                        .formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt)) ?? String(batch.preparedAt.prefix(10))
                    Text("\(day) · Cooked \(batch.cookedServings.servingsText)").font(.callout)
                }
            }
        }
    }
}

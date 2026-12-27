import SwiftUI

/// Dinners for the next seven days, shared at home.
struct PlanScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @State private var path: [String] = []
    @State private var cooking: CookingSession?
    @State private var isSuggesting = false
    @State private var adding: Day?
    @State private var problem: String?

    var body: some View {
        let days = (0..<7).map { Day.today.adding($0) }
        NavigationStack(path: $path) {
            List {
                KitchenNotes(problem: problem)
                Section {
                    Button("Suggest dinners", systemImage: "sparkles") { isSuggesting = true }
                } footer: { Text("Picked from recipes you have, your pantry and leftovers. Nothing joins the plan until you say so.") }
                ForEach(days) { day in
                    Section(day == .today ? "Today" : day.title) {
                        let meals = kitchen.library.plan.filter { $0.date == day.text }.sorted { Self.order($0) < Self.order($1) }
                        ForEach(meals) { meal in row(meal) }
                        if !meals.contains(where: { $0.slot == "Dinner" }) { Button("Add a dinner", systemImage: "plus") { adding = day } }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("Plan")
            .refreshable { await kitchen.refresh() }
            .navigationDestination(for: String.self) { id in
                if let recipe = kitchen.library.byID[id] { RecipeScreen(recipe: recipe, open: { path.append($0) }, cook: { cooking = CookingSession(recipe: recipe, servings: $0) }) }
                else { ContentUnavailableView("This recipe was deleted", systemImage: "book.closed") }
            }
        }
        .fullScreenCover(item: $cooking) { CookingScreen(session: $0) }
        .sheet(isPresented: $isSuggesting) { SuggestScreen() }
        .sheet(item: $adding) { ChooseDinnerSheet(day: $0) }
    }
    private static func order(_ meal: PlannedMeal) -> Int { ["Breakfast", "Lunch", "Dinner", "Snack"].firstIndex(of: meal.slot) ?? 4 }

    private func row(_ meal: PlannedMeal) -> some View {
        let recipe = kitchen.library.byID[meal.recipeId]
        return Button { path.append(meal.recipeId) } label: {
            DinnerRow(title: recipe?.title ?? "A saved meal", photo: recipe?.images.first,
                      detail: [meal.slot == "Dinner" ? nil : meal.slot, meal.done ? "Done" : meal.kind == "leftover" ? "Leftovers" : "Cook \(meal.cookServings.servingsText)", recipe?.nutrition?.calories.map { "\(Nutrient.calories.text($0)) calories a serving" }].compactMap(\.self).joined(separator: ", "))
        }
        .buttonStyle(.plain)
        .swipeActions {
            if !meal.done { Button("Remove", systemImage: "trash", role: .destructive) { Task { problem = await kitchen.change("plan.delete", ["id": meal.id]) } } }
        }
    }
}

/// What went wrong with a change, and whether this phone's copy may be old.
struct KitchenNotes: View {
    let problem: String?
    @Environment(Kitchen.self) private var kitchen
    var body: some View {
        if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
        else if kitchen.problem != nil { Label("Not up to date. Showing what’s saved on this phone.", systemImage: "wifi.slash").font(.callout).foregroundStyle(.muted) }
    }
}

struct DinnerRow: View {
    let title: String, photo: String?, detail: String
    var body: some View {
        HStack(spacing: 12) {
            PhotoView(reference: photo).frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(.muted)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Suggested dinners to look over, swap or skip.
private struct SuggestScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var week: WeekSuggestion?
    @State private var problem: String?
    @State private var isSaving = false
    @State private var cooking: CookingSession?
    /// Kept the same when saving is tried again, so the week can't be added twice.
    @State private var saveID = UUID().uuidString

    var body: some View {
        NavigationStack {
            List {
                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
                if let week {
                    if week.dinners.isEmpty { Text("There’s nothing to suggest. Every evening may be planned already, or your recipes need a few more details.").foregroundStyle(.muted) }
                    ForEach(week.dinners) { dinner in
                        Section(dinner.date.title) {
                            NavigationLink(value: dinner.choice.recipeId) {
                                DinnerRow(title: dinner.choice.title, photo: kitchen.library.byID[dinner.choice.recipeId]?.images.first, detail: detail(dinner))
                            }
                            HStack {
                                let swaps = week.swaps(for: dinner)
                                Menu("Swap", systemImage: "arrow.triangle.2.circlepath") {
                                    ForEach(swaps) { swap in Button { change { $0.swap(dinner.date, to: swap, recipeServings: kitchen.library.byID[swap.recipeId]?.servings ?? 0) } } label: { Text(swap.title); Text(swap.why) } }
                                }
                                .disabled(swaps.isEmpty)
                                Spacer()
                                Button("Skip") { change { $0.skip(dinner.date) } }.accessibilityLabel("Skip \(dinner.date.title)")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    let open = openDays(week)
                    if !open.isEmpty && !week.dinners.isEmpty { Text("Still open: \(open.map { $0 == .today ? "today" : $0.date.formatted(.dateTime.weekday(.wide)) }.formatted()).").font(.footnote).foregroundStyle(.muted).listRowBackground(Color.clear) }
                    if !week.dinners.isEmpty {
                        Button(isSaving ? "Adding…" : "Use this plan", action: save).wideAction().disabled(isSaving)
                        Text("Everyone at home will see it. Calories are for one serving.").font(.footnote).foregroundStyle(.muted).listRowBackground(Color.clear)
                    }
                } else if problem == nil { HStack { Spacer(); ProgressView("Looking through your recipes…"); Spacer() }.listRowBackground(Color.clear) }
                else { Button("Try again") { problem = nil; Task { await load() } } }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("Suggested dinners")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .navigationDestination(for: String.self) { id in
                if let recipe = kitchen.library.byID[id] { RecipeScreen(recipe: recipe, open: { _ in }, cook: { cooking = CookingSession(recipe: recipe, servings: $0) }) }
            }
            .fullScreenCover(item: $cooking) { CookingScreen(session: $0) }
        }
        .interactiveDismissDisabled(isSaving)
        .task { if week == nil { await load() } }
    }
    /// Evenings with no dinner, planned or suggested.
    private func openDays(_ week: WeekSuggestion) -> [Day] {
        let taken = Set(week.dinners.map(\.date.text) + kitchen.library.plan.filter { $0.slot == "Dinner" }.map(\.date))
        return (0..<7).map { Day.today.adding($0) }.filter { !taken.contains($0.text) }
    }
    private func detail(_ dinner: WeekSuggestion.Dinner) -> String {
        [dinner.choice.calories.map { "\(dinner.choice.estimated ? "About " : "")\(Nutrient.calories.text($0)) calories" }, dinner.isLeftover ? "Leftovers" : nil].compactMap(\.self).joined(separator: ", ") + (dinner.choice.why.isEmpty ? "" : "\n" + dinner.choice.why)
    }
    private func change(_ edit: (inout WeekSuggestion) -> Void) {
        guard var new = week else { return }
        edit(&new)
        (week, saveID) = (new, UUID().uuidString)
    }
    private func load() async {
        do { week = try await kitchen.server.suggestWeek(from: .today, days: 7, goals: kitchen.goals(on: .today)) }
        catch { if !Task.isCancelled { problem = error as? ServerError == .server(404) ? "This needs a newer version of the HealthyTracking server." : (error as? ServerError)?.message ?? ServerError.offline.message } }
    }
    private func save() {
        guard let week else { return }
        isSaving = true
        Task {
            do {
                try await kitchen.server.command("plan.week", id: saveID, ["meals": week.meals])
                await kitchen.catchUp()
                dismiss()
            } catch { problem = (error as? ServerError)?.message ?? ServerError.offline.message }
            isSaving = false
        }
    }
}

/// Puts one recipe on one evening.
private struct ChooseDinnerSheet: View {
    let day: Day
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var search = RecipeSearch()
    @State private var problem: String?
    @State private var saving: String?

    private struct NewMeal: Encodable, Sendable { let date: Day, slot = "Dinner", kind = "cook", recipeId: String, cookServings: Double, eatServings: Double; enum CodingKeys: CodingKey { case date, slot, kind, recipeId, cookServings, eatServings } }

    var body: some View {
        NavigationStack {
            List {
                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
                ForEach(search.results(in: kitchen.library)) { recipe in
                    Button { choose(recipe) } label: {
                        HStack {
                            DinnerRow(title: recipe.title, photo: recipe.images.first, detail: recipe.nutrition?.calories.map { "\(Nutrient.calories.text($0)) calories a serving" } ?? "Calories not worked out yet")
                            if saving == recipe.id { ProgressView() }
                        }
                    }
                    .buttonStyle(.plain).disabled(saving != nil)
                }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .searchable(text: $search.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Recipe, ingredient or tag")
            .navigationTitle("Dinner, \(day.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
    }
    private func choose(_ recipe: Recipe) {
        saving = recipe.id
        // Two people eat unless the recipe makes less; the website can set other amounts.
        let cook = max(recipe.servings, 1)
        Task {
            problem = await kitchen.change("plan.save", NewMeal(date: day, recipeId: recipe.id, cookServings: cook, eatServings: min(cook, 2)))
            saving = nil
            if problem == nil { dismiss() }
        }
    }
}

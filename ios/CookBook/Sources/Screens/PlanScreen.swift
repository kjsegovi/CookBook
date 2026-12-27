import SwiftUI

/// Meals for the next days, shared at home.
struct PlanScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @State private var path: [String] = []
    @State private var cooking: CookingSession?
    @State private var sheet: Sheet?
    @State private var problem: String?

    private enum Sheet: Identifiable {
        case quiz, choices, week, meal(MealSpot)
        var id: String { switch self { case .quiz: "quiz"; case .choices: "choices"; case .week: "week"; case .meal(let spot): spot.id } }
    }

    var body: some View {
        let planner = kitchen.planner, slots = planner.saved.choices?.slots ?? ["Dinner"]
        // Far enough to show a week that was planned early.
        let last = kitchen.library.plan.map(\.date).max() ?? "", days = (0..<14).map { Day.today.adding($0) }.filter { $0 < Day.today.adding(7) || $0.text <= last }
        NavigationStack(path: $path) {
            List {
                KitchenNotes(problem: problem ?? planner.problem)
                if planner.saved.choices == nil {
                    Section {
                        Button("Plan my weeks", systemImage: "sparkles") { sheet = .quiz }
                    } footer: { Text("A few questions set your goals. Then you get a set of meals each week, from your recipes, pantry and leftovers.") }
                } else if kitchen.planner.proposal(in: kitchen.library) != nil { WeekReadySection { sheet = .week } }
                else if planner.isPreparing || planner.isFinding { HStack { Spacer(); ProgressView("Choosing your meals…"); Spacer() }.listRowBackground(Color.clear) }
                else {
                    Section {
                        Button("Suggest meals", systemImage: "sparkles", action: suggest)
                    } footer: { Text("For the days still open. Nothing joins the plan until you say so.") }
                }
                ForEach(days) { day in
                    Section(day == .today ? "Today" : day.title) {
                        let meals = kitchen.library.plan.filter { $0.date == day.text }.sorted { Self.order($0.slot) < Self.order($1.slot) }
                        ForEach(meals) { meal in row(meal, day) }
                        ForEach(slots.filter { slot in !meals.contains { $0.slot == slot } }, id: \.self) { slot in
                            Button("Add \(slot.lowercased())", systemImage: "plus") { sheet = .meal(MealSpot(day: day, slot: slot, place: .open)) }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("Plan")
            .refreshable { await kitchen.refresh() }
            .toolbar {
                if planner.saved.choices != nil { ToolbarItem(placement: .primaryAction) { Button("How meals are planned", systemImage: "slider.horizontal.3") { sheet = .choices } } }
            }
            .navigationDestination(for: String.self) { id in
                if let recipe = kitchen.library.byID[id] { RecipeScreen(recipe: recipe, open: { path.append($0) }, cook: { cooking = CookingSession(recipe: recipe, servings: $0) }) }
                else { ContentUnavailableView("This recipe was deleted", systemImage: "book.closed") }
            }
        }
        .fullScreenCover(item: $cooking) { CookingScreen(session: $0) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .quiz: QuizScreen()
            case .choices: PlanChoicesScreen()
            case .week: WeekScreen()
            case .meal(let spot): ChangeMealSheet(spot: spot)
            }
        }
    }
    static func order(_ slot: String) -> Int { ["Breakfast", "Lunch", "Dinner", "Snack"].firstIndex(of: slot) ?? 4 }

    private func suggest() {
        problem = nil
        Task {
            await kitchen.planner.prepareNow(goals: kitchen.diary.log.goals.values)
            if kitchen.planner.proposal(in: kitchen.library) != nil || kitchen.planner.isFinding { sheet = .week }
            else if kitchen.planner.problem == nil { problem = "There’s nothing to suggest. Every meal may be planned already, or your recipes need a few more details." }
        }
    }
    private func row(_ meal: PlannedMeal, _ day: Day) -> some View {
        let recipe = kitchen.library.byID[meal.recipeId]
        return HStack {
            Button { path.append(meal.recipeId) } label: {
                DinnerRow(title: recipe?.title ?? "A saved meal", photo: recipe?.images.first,
                          detail: [meal.slot, meal.done ? "done" : meal.kind == "leftover" ? "leftovers" : "cook \(meal.cookServings.servingsText)", recipe?.nutrition?.calories.map { "\(Nutrient.calories.text($0)) calories a serving" }].compactMap(\.self).joined(separator: ", "))
            }
            .buttonStyle(.plain)
            if !meal.done { Button("Change") { sheet = .meal(MealSpot(day: day, slot: meal.slot, place: .planned(meal))) }.buttonStyle(.borderless).accessibilityLabel("Change \(meal.slot.lowercased()), \(day.title)") }
        }
        .swipeActions {
            if !meal.done { Button("Remove", systemImage: "trash", role: .destructive) { Task { problem = await kitchen.change("plan.delete", ["id": meal.id]) } } }
        }
    }
}

/// Says a new set of meals is waiting. Empty when there is none.
struct WeekReadySection: View {
    let open: () -> Void
    @Environment(Kitchen.self) private var kitchen
    var body: some View {
        if let week = kitchen.planner.proposal(in: kitchen.library), let first = week.dinners.map(\.date).min(), let last = week.dinners.map(\.date).max() {
            Section {
                Button(action: open) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your meals are ready").font(.heading(.title3))
                            Text("^[\(week.dinners.count) meal](inflect: true), \(first == .today ? "today" : first.short) to \(last.short)").font(.footnote).foregroundStyle(.muted)
                        }
                        Spacer(minLength: 8)
                        Text("Look").fontWeight(.semibold).foregroundStyle(.accent)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
extension Day {
    /// "Mon, Jan 4".
    var short: String { date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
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

/// The proposed set of meals, to look over, change or skip. It joins the shared plan only when the person says so.
struct WeekScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var isSaving = false
    @State private var cooking: CookingSession?
    @State private var changing: MealSpot?
    @State private var fresh: [RecipeIdea] = []
    /// A new recipe that still needs a day.
    @State private var added: Recipe?
    @State private var opening: RecipeIdea?
    @State private var isFinding = false

    var body: some View {
        let week = kitchen.planner.proposal(in: kitchen.library)
        NavigationStack {
            List {
                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
                newRecipes(week)
                if let week {
                    ForEach(days(week)) { day in
                        Section(day == .today ? "Today" : day.title) {
                            ForEach(week.dinners.filter { $0.date == day }) { dinner in meal(dinner) }
                        }
                    }
                    if !week.note.isEmpty { Text(week.note).font(.footnote).foregroundStyle(.muted).listRowBackground(Color.clear) }
                    Section {
                        ForEach(fresh.prefix(4)) { idea in Button { opening = idea } label: { IdeaRow(idea: idea) }.buttonStyle(.plain) }
                        Button("Look for something else with Claude", systemImage: "sparkles") { isFinding = true }
                    } header: { Text("Try something new") } footer: { Text("From recipe sites and videos. You check a recipe first, then choose its day.") }
                    Button(isSaving ? "Adding…" : "Use this plan", action: save).wideAction().disabled(isSaving).listRowSeparator(.hidden)
                    Text((week.dinners.contains { week.newRecipe($0.choice.recipeId) != nil } ? "New recipes are saved to your cookbook. " : "") + "Everyone at home will see the plan. Calories are for one serving.").font(.footnote).foregroundStyle(.muted).listRowBackground(Color.clear).listRowSeparator(.hidden)
                    Button("Not this week") { kitchen.planner.finish(); dismiss() }.frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden).disabled(isSaving)
                } else if !kitchen.planner.isFinding { Text("Nothing is waiting. You can ask for new suggestions on the Plan page.").foregroundStyle(.muted) }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("Your meals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .navigationDestination(for: String.self) { id in
                if let recipe = kitchen.library.byID[id] ?? week?.newRecipe(id)?.recipe { RecipeScreen(recipe: recipe, open: { _ in }, cook: { cooking = CookingSession(recipe: recipe, servings: $0) }) }
            }
            .navigationDestination(item: $opening) { idea in OpenLinkScreen(link: idea.url) { keep($0) } }
            .navigationDestination(isPresented: $isFinding) { FindRecipesScreen(slot: kitchen.planner.saved.choices?.slots.last ?? "Dinner") { keep($0) } }
            .fullScreenCover(item: $cooking) { CookingScreen(session: $0) }
        }
        .interactiveDismissDisabled(isSaving)
        .sheet(item: $changing) { ChangeMealSheet(spot: $0) }
        .confirmationDialog(added.map { "Which day for \($0.title)?" } ?? "", isPresented: Binding(get: { added != nil }, set: { if !$0 { added = nil } }), titleVisibility: .visible, presenting: added) { recipe in
            ForEach(week?.dinners.filter { !$0.isLeftover } ?? []) { dinner in
                Button("\(dinner.date == .today ? "Today" : dinner.date.short), instead of \(dinner.choice.title)") { put(recipe, on: dinner.id) }
            }
            Button("No day yet", role: .cancel) {}
        }
        .task { if fresh.isEmpty { fresh = (try? await kitchen.server.recommendations()) ?? [] } }
    }
    /// Says Claude is still looking, or offers to look when the set has nothing new.
    @ViewBuilder private func newRecipes(_ week: WeekSuggestion?) -> some View {
        let planner = kitchen.planner, wanted = planner.saved.choices?.newRecipes ?? 0
        if planner.isFinding {
            HStack(spacing: 12) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude is finding new recipes")
                    Text("This can take two minutes. They’ll join your set here.").font(.footnote).foregroundStyle(.muted)
                }
            }
        } else if wanted > 0, let week, !week.dinners.contains(where: { week.newRecipe($0.choice.recipeId) != nil }) {
            VStack(alignment: .leading, spacing: 8) {
                if let problem = planner.findingProblem { Text(problem).font(.callout).foregroundStyle(.muted) }
                Button(planner.findingProblem == nil ? "Add new recipes from Claude" : "Look again", systemImage: "sparkles") { Task { await planner.findNewRecipes(goals: kitchen.diary.log.goals.values) } }
            }
        }
    }
    private func days(_ week: WeekSuggestion) -> [Day] { Array(Set(week.dinners.map(\.date))).sorted() }

    @ViewBuilder private func meal(_ dinner: WeekSuggestion.Dinner) -> some View {
        NavigationLink(value: dinner.choice.recipeId) {
            let new = kitchen.planner.saved.proposal?.week.newRecipe(dinner.choice.recipeId)
            VStack(alignment: .leading, spacing: 6) {
                DinnerRow(title: dinner.choice.title, photo: kitchen.library.byID[dinner.choice.recipeId]?.images.first ?? new?.recipe.images.first, detail: detail(dinner))
                if let new, !dinner.isLeftover { HStack(spacing: 5) {
                    Image(systemName: new.isVideo ? "play.rectangle" : "globe").accessibilityHidden(true)
                    Text("New, from \(new.from)")
                }.font(.footnote).foregroundStyle(.accent).padding(.leading, 64) }
            }
        }
        HStack {
            Button("Change", systemImage: "arrow.triangle.2.circlepath") { changing = MealSpot(day: dinner.date, slot: dinner.slot, place: .proposed(dinner.id)) }
                .accessibilityLabel("Change \(dinner.slot.lowercased()), \(dinner.date.title)")
            Spacer()
            Button("Skip") { kitchen.planner.edit { $0.skip(dinner.id) } }.accessibilityLabel("Skip \(dinner.slot.lowercased()), \(dinner.date.title)")
        }
        .buttonStyle(.borderless)
    }
    private func detail(_ dinner: WeekSuggestion.Dinner) -> String {
        [dinner.slot, dinner.choice.calories.map { "\(dinner.choice.estimated ? "about " : "")\(Nutrient.calories.text($0)) calories" }, dinner.isLeftover ? "leftovers" : nil].compactMap(\.self).joined(separator: ", ") + (dinner.choice.why.isEmpty ? "" : "\n" + dinner.choice.why)
    }
    private func keep(_ recipe: Recipe) {
        (opening, isFinding) = (nil, false)
        fresh.removeAll { $0.url == recipe.sourceUrl }
        // The question waits until the page has slid away.
        Task { try? await Task.sleep(for: .milliseconds(600)); added = recipe }
    }
    private func put(_ recipe: Recipe, on id: String) { kitchen.planner.edit { $0.swap(id, to: DinnerChoice(recipe), recipeServings: recipe.servings) } }
    private func save() {
        guard let week = kitchen.planner.proposal(in: kitchen.library), let id = kitchen.planner.saved.proposal?.saveID else { return }
        (isSaving, problem) = (true, nil)
        Task {
            do {
                // The plan can only name saved recipes. Each keeps its id, so trying again can't add it twice.
                let used = Set(week.dinners.map(\.choice.recipeId))
                for new in week.found ?? [] where used.contains(new.recipe.id) && kitchen.library.byID[new.recipe.id] == nil { try await kitchen.server.command("recipe.save", new.recipe) }
                try await kitchen.server.command("plan.week", id: id, ["meals": week.meals])
                kitchen.planner.finish()
                await kitchen.catchUp()
                dismiss()
            } catch { problem = CookbookServer.explain(error) }
            isSaving = false
        }
    }
}

/// One meal on one day, and what is there now.
struct MealSpot: Identifiable {
    enum Place { case open, planned(PlannedMeal), proposed(WeekSuggestion.Dinner.ID) }
    let day: Day, slot: String, place: Place
    var id: String { day.text + slot }
}

/// Another recipe for one meal: a saved one, a new one, or something Claude finds.
struct ChangeMealSheet: View {
    let spot: MealSpot
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var search = RecipeSearch()
    @State private var best: [DinnerChoice]?
    @State private var problem: String?
    @State private var saving: String?

    private struct NewMeal: Encodable, Sendable { let date: Day, slot: String, kind = "cook", recipeId: String, cookServings: Double, eatServings: Double; enum CodingKeys: CodingKey { case date, slot, kind, recipeId, cookServings, eatServings } }
    private var category: String { spot.slot == "Breakfast" ? "Breakfast" : "Entrées" }

    var body: some View {
        NavigationStack {
            List {
                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
                if search.text.isEmpty {
                    Section {
                        NavigationLink { NewRecipeScreen(category: category, saved: choose) } label: { Label("Make a new recipe", systemImage: "square.and.pencil") }
                        NavigationLink { FindRecipesScreen(slot: spot.slot, saved: choose) } label: { Label("Find something new with Claude", systemImage: "sparkles") }
                    }
                    if let best, !best.isEmpty {
                        Section("Best fits from your recipes") {
                            ForEach(best) { choice in
                                if let recipe = kitchen.library.byID[choice.recipeId] {
                                    row(recipe, [choice.calories.map { "\(choice.estimated ? "About " : "")\(Nutrient.calories.text($0)) calories a serving" }, choice.why].compactMap(\.self).joined(separator: "\n"))
                                }
                            }
                        }
                    } else if best == nil { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
                }
                Section(search.text.isEmpty ? "All recipes" : "Found") {
                    ForEach(search.results(in: kitchen.library)) { recipe in row(recipe, recipe.nutrition?.calories.map { "\(Nutrient.calories.text($0)) calories a serving" } ?? "Calories not worked out yet") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .searchable(text: $search.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Recipe, ingredient or tag")
            .navigationTitle("\(spot.slot), \(spot.day.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .task {
            guard best == nil else { return }
            // Recipes in the set being made aren't on the plan yet, so the server is told about them.
            let used = kitchen.planner.saved.proposal?.week.dinners.map(\.choice.recipeId) ?? []
            best = (try? await kitchen.server.suggestRecipes(for: spot.slot, on: spot.day, goals: kitchen.diary.log.goals.values, choices: kitchen.planner.saved.choices ?? PlanChoices(), except: used)) ?? []
        }
    }
    private func row(_ recipe: Recipe, _ detail: String) -> some View {
        Button { choose(recipe) } label: {
            HStack {
                DinnerRow(title: recipe.title, photo: recipe.images.first, detail: detail)
                if saving == recipe.id { ProgressView() }
            }
        }
        .buttonStyle(.plain).disabled(saving != nil)
    }
    private func choose(_ recipe: Recipe) {
        switch spot.place {
        case .proposed(let id):
            kitchen.planner.edit { $0.swap(id, to: DinnerChoice(recipe), recipeServings: recipe.servings) }
            dismiss()
        case .planned(let meal): save(recipe) { await kitchen.change("plan.change", ["id": meal.id, "recipeId": recipe.id]) }
        case .open:
            let eat = kitchen.planner.saved.choices?.servings ?? min(max(recipe.servings, 1), 2)
            save(recipe) { await kitchen.change("plan.save", NewMeal(date: spot.day, slot: spot.slot, recipeId: recipe.id, cookServings: max(recipe.servings, eat), eatServings: eat)) }
        }
    }
    private func save(_ recipe: Recipe, _ change: @escaping () async -> String?) {
        saving = recipe.id
        Task {
            problem = await change()
            saving = nil
            if problem == nil { dismiss() }
        }
    }
}

import SwiftUI

/// Meals for the next days, new ideas, the meal planner and the recipes, shared at home.
struct PlanScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @State private var path: [PlanPage] = []
    /// Lives here, above the pages, so folding the phone can't end a cook or lose the step.
    @State private var cooking: CookingSession?
    @State private var sheet: PlanSheet?
    @State private var problem: String?
    @State private var ideas: [RecipeIdea] = []

    var body: some View {
        let planner = kitchen.planner, meals = nextMeals, recipes = Array(kitchen.library.recipes.sorted { ($0.favorite ? 1 : 0, $0.createdAt) > ($1.favorite ? 1 : 0, $1.createdAt) }.prefix(4))
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    KitchenNotes(problem: problem ?? planner.problem)
                    CardsTitle("This week", link: "View all") { path.append(.days) }
                    if meals.isEmpty {
                        Button { path.append(.days) } label: { Label("Nothing planned yet. Add a meal", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(.borderless).card()
                    } else {
                        shelf { ForEach(meals) { meal in mealCard(meal) } }
                    }
                    CardsTitle("New ideas for you", link: "Find more") { path.append(.find) }
                    if ideas.isEmpty {
                        Button { path.append(.find) } label: { Label("Look for recipes with Claude", systemImage: "sparkles").frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(.borderless).card()
                    } else {
                        shelf { ForEach(ideas.prefix(8)) { idea in ideaCard(idea) } }
                    }
                    planCard
                    CardsTitle("My recipes", link: "View all") { path.append(.recipes) }
                    VStack(spacing: 8) {
                        ForEach(recipes) { recipe in
                            Button { path.append(.recipe(recipe.id)) } label: {
                                CardRow(title: recipe.title, detail: "\(recipe.nutrition?.calories.map { "\(Nutrient.calories.text($0)) cal" } ?? "Calories not worked out"), 1 serving")
                            }
                            .buttonStyle(.plain)
                        }
                        if recipes.isEmpty { Button("Add your first recipe", systemImage: "plus") { sheet = .newRecipe }.buttonStyle(.borderless).card() }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            .onSky()
            .navigationTitle("Plan")
            .refreshable { await kitchen.refresh(); await loadIdeas() }
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("New recipe", systemImage: "plus") { sheet = .newRecipe } } }
            .navigationDestination(for: PlanPage.self) { page in
                switch page {
                case .days: PlanDays(sheet: $sheet, open: open)
                case .recipes: RecipesScreen(open: open, cook: { cooking = $0 })
                case .find: FindRecipesScreen(slot: planner.saved.choices?.slots.last ?? "Dinner", saved: show)
                case .idea(let link): OpenLinkScreen(link: link, saved: show)
                case .recipe(let id):
                    if let recipe = kitchen.library.byID[id] { RecipeScreen(recipe: recipe, open: open, cook: { cooking = CookingSession(recipe: recipe, servings: $0) }) }
                    else { ContentUnavailableView("This recipe was deleted", systemImage: "book.closed") }
                }
            }
        }
        .fullScreenCover(item: $cooking) { CookingScreen(session: $0) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .quiz: QuizScreen()
            case .choices: PlanChoicesScreen()
            case .week: WeekScreen()
            case .meal(let spot): ChangeMealSheet(spot: spot)
            case .newRecipe: NewRecipeSheet { recipe in self.sheet = nil; path.append(.recipe(recipe.id)) }
            }
        }
        .task { if ideas.isEmpty { await loadIdeas() } }
    }
    static func order(_ slot: String) -> Int { ["Breakfast", "Lunch", "Dinner", "Snack"].firstIndex(of: slot) ?? 4 }

    private func open(_ id: String) { path.append(.recipe(id)) }
    /// A recipe that was just saved takes the place of the page it came from.
    private func show(_ recipe: Recipe) { path = [.recipe(recipe.id)] }
    private func loadIdeas() async { if let new = try? await kitchen.server.recommendations() { ideas = new } }
    private var nextMeals: [PlannedMeal] {
        let first = Day.today.text, last = Day.today.adding(6).text
        return kitchen.library.plan.filter { $0.date >= first && $0.date <= last && !$0.done }.sorted { ($0.date, Self.order($0.slot)) < ($1.date, Self.order($1.slot)) }
    }

    private func shelf(@ViewBuilder _ cards: () -> some View) -> some View {
        ScrollView(.horizontal) { HStack(alignment: .top, spacing: 10) { cards() }.fixedSize(horizontal: false, vertical: true) }
            .scrollIndicators(.hidden).scrollClipDisabled()
    }
    private func mealCard(_ meal: PlannedMeal) -> some View {
        let recipe = kitchen.library.byID[meal.recipeId], day = (0..<7).map { Day.today.adding($0) }.first { $0.text == meal.date } ?? .today
        let when = day == .today ? (meal.slot == "Dinner" ? "Tonight" : "Today, \(meal.slot.lowercased())") : day.date.formatted(.dateTime.weekday(.wide)) + (meal.slot == "Dinner" ? "" : ", \(meal.slot.lowercased())")
        return Button { open(meal.recipeId) } label: {
            ShelfCard(tag: when, title: (recipe?.title ?? "A saved meal") + (meal.kind == "leftover" ? ", leftovers" : ""), detail: recipe?.nutrition?.calories.map { "\(Nutrient.calories.text($0)) cal" } ?? "", photo: .some(recipe?.images.first))
        }
        .buttonStyle(.plain)
    }
    private func ideaCard(_ idea: RecipeIdea) -> some View {
        let facts = [idea.calories.map { "\(Nutrient.calories.text($0)) cal" }, idea.protein.map { "\(Nutrient.protein.text($0)) protein" }, idea.minutes.map(\.minutesText)].compactMap(\.self)
        return Button { path.append(.idea(idea.url)) } label: { ShelfCard(tag: idea.from, title: idea.title, detail: facts.isEmpty ? idea.why : facts.joined(separator: ", "), photo: nil) }.buttonStyle(.plain)
    }
    @ViewBuilder private var planCard: some View {
        let planner = kitchen.planner
        VStack(spacing: 0) {
            if planner.saved.choices == nil { planRow("A few questions, then a set of meals each week that fits your goals") { sheet = .quiz } }
            else if let week = planner.proposal(in: kitchen.library) { planRow("Your set is ready: \(week.dinners.count) meals that fit your goals") { sheet = .week } }
            else if planner.isPreparing || planner.isFinding { ProgressView("Choosing your meals…").frame(maxWidth: .infinity).padding(.vertical, 8) }
            else { planRow("Suggest meals for the days still open") { suggest() } }
            if planner.saved.choices != nil {
                Divider().padding(.vertical, 10)
                Button("How meals are planned", systemImage: "slider.horizontal.3") { sheet = .choices }.font(.subheadline.weight(.semibold)).buttonStyle(.borderless).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
        }
        .card().padding(.top, 8)
    }
    private func planRow(_ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "calendar").font(.title3).foregroundStyle(.accent).frame(width: 44, height: 44).background(.wash, in: .rect(cornerRadius: 10)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Meal planner").font(.headline)
                    Text(detail).font(.footnote).foregroundStyle(.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
    }
    private func suggest() {
        problem = nil
        Task {
            await kitchen.planner.prepareNow(goals: kitchen.diary.log.goals.values)
            if kitchen.planner.proposal(in: kitchen.library) != nil || kitchen.planner.isFinding { sheet = .week }
            else if kitchen.planner.problem == nil { problem = "There’s nothing to suggest. Every meal may be planned already, or your recipes need a few more details." }
        }
    }
}

enum PlanPage: Hashable { case days, recipes, find, idea(String), recipe(String) }
enum PlanSheet: Identifiable {
    case quiz, choices, week, newRecipe, meal(MealSpot)
    var id: String {
        switch self {
        case .quiz: "quiz"
        case .choices: "choices"
        case .week: "week"
        case .newRecipe: "new"
        case .meal(let spot): spot.id
        }
    }
}

/// A card on a shelf that scrolls sideways.
private struct ShelfCard: View {
    let tag: String, title: String, detail: String
    /// Nil leaves the picture out. A missing reference shows the quiet placeholder.
    let photo: String??
    @ScaledMetric private var width = 200.0
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let photo { PhotoView(reference: photo).frame(height: 116) }
            VStack(alignment: .leading, spacing: 7) {
                Text(tag).font(.caption.weight(.semibold)).lineLimit(1).padding(.horizontal, 7).padding(.vertical, 4).background(.wash, in: .rect(cornerRadius: 5))
                Text(title).font(.headline).multilineTextAlignment(.leading).lineLimit(4)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.muted).multilineTextAlignment(.leading).lineLimit(3) }
            }
            .padding(13)
            Spacer(minLength: 0)
        }
        .frame(width: min(width, 320), alignment: .leading).frame(maxHeight: .infinity)
        .background(.card).clipShape(.rect(cornerRadius: 16)).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
struct CardRow: View {
    let title: String, detail: String
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.muted)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
        }
        .card(14).contentShape(.rect).accessibilityElement(children: .combine)
    }
}

/// Every meal, day by day, to add, change or remove.
private struct PlanDays: View {
    @Binding var sheet: PlanSheet?
    let open: (String) -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var problem: String?

    var body: some View {
        // Far enough to show a week that was planned early.
        let slots = kitchen.planner.saved.choices?.slots ?? ["Dinner"], last = kitchen.library.plan.map(\.date).max() ?? ""
        let days = (0..<14).map { Day.today.adding($0) }.filter { $0 < Day.today.adding(7) || $0.text <= last }
        List {
            KitchenNotes(problem: problem)
            ForEach(days) { day in
                Section(day == .today ? "Today" : day.title) {
                    let meals = kitchen.library.plan.filter { $0.date == day.text }.sorted { PlanScreen.order($0.slot) < PlanScreen.order($1.slot) }
                    ForEach(meals) { meal in row(meal, day) }
                    ForEach(slots.filter { slot in !meals.contains { $0.slot == slot } }, id: \.self) { slot in
                        Button("Add \(slot.lowercased())", systemImage: "plus") { sheet = .meal(MealSpot(day: day, slot: slot, place: .open)) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("This week")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await kitchen.refresh() }
    }
    private func row(_ meal: PlannedMeal, _ day: Day) -> some View {
        let recipe = kitchen.library.byID[meal.recipeId]
        return HStack {
            Button { open(meal.recipeId) } label: {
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

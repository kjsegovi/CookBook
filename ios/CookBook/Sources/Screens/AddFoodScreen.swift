import SwiftUI

/// Finds a food by name, barcode, recipe, or what was logged before. It stays open, so a whole meal can be added in one go.
struct AddFoodScreen: View {
    /// The step to begin at, when a widget or control asked for one.
    enum Start: Equatable { case barcode, photo, search }
    let day: Day
    @State var meal: Meal
    var start: Start?
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var hasStarted = false
    @FocusState private var isSearching: Bool
    @State private var text = ""
    @State private var tab = Tab.history
    @State private var sort = Sort.recent
    @State private var results: [Food]?
    @State private var searching: Task<Void, Never>?
    @State private var problem: String?
    @State private var open: Destination?
    @State private var isScanning = false
    @State private var habit: Habit?
    /// What was logged before this page opened, so rows don't move while foods are added.
    @State private var history: [LoggedFood] = []
    @State private var meals: [PastMeal] = []
    /// What each check mark added, to take it back.
    @State private var added: [String: [LogEntry]] = [:]

    private enum Tab: String, CaseIterable { case history = "History", meals = "My meals", recipes = "My recipes", foods = "My foods" }
    private enum Sort: String, CaseIterable, Identifiable { case recent = "Most recent", often = "Most often", name = "A to Z"; var id: String { rawValue } }
    private enum Habit: String, Identifiable { case water, weight, exercise; var id: String { rawValue } }
    private enum Destination: Hashable { case food(Food), recipe(String), again(LoggedFood), byHand(String), photo, describe(String, asksAtOnce: Bool) }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    TabStrip(choices: Tab.allCases, name: \.rawValue, selection: $tab).onPage()
                    if typed.isEmpty, tab == .history { ways.onPage() }
                }
                .listSectionSeparator(.hidden)
                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
                switch tab {
                case .history:
                    recents
                    if !typed.isEmpty { recipeRows(limit: 5, title: "From your recipes"); foods }
                case .meals: pastMeals
                case .recipes: recipeRows(limit: 100, title: nil)
                case .foods: myFoods
                }
            }
            .listRowSpacing(8)
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("Add food")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods, brands, recipes")
            .searchFocused($isSearching)
            .onSubmit(of: .search, search)
            .onChange(of: text) { stopSearching() }
            .toolbar {
                ToolbarItem(placement: .principal) { mealMenu }
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { if typed.isEmpty, !isSearching { dock } }
            .navigationDestination(item: $open) { destination in
                switch destination {
                case .food(let food): FoodAmountScreen(food: food, day: day, meal: meal, done: back)
                case .recipe(let id): if let recipe = kitchen.library.byID[id] { LogRecipeScreen(recipe: recipe, day: day, meal: meal, done: back) }
                case .again(let food): AgainScreen(food: food, day: day, meal: meal, done: back)
                case .photo: MealPhotoScreen(day: day, meal: meal, server: kitchen.server, done: back)
                case .describe(let words, let asksAtOnce): DescribeFoodScreen(words, asksAtOnce: asksAtOnce, day: day, meal: meal, server: kitchen.server, done: back)
                case .byHand(let name): TypedFoodScreen(name: name, day: day, meal: meal, done: back)
                }
            }
            .fullScreenCover(isPresented: $isScanning) { BarcodeScreen(found: found, cancel: { isScanning = false }) }
            .sheet(item: $habit) { habit in
                switch habit {
                case .water: DrinkSheet(day: day)
                case .weight: WeightSheet(day: day)
                case .exercise: ExerciseSheet(day: day)
                }
            }
        }
        .onAppear {
            guard !hasStarted else { return }
            hasStarted = true
            history = kitchen.diary.recentFoods(limit: 300)
            meals = PastMeal.all(in: kitchen.diary.log.entries)
            switch start {
            case .barcode: isScanning = true
            case .search: isSearching = true
            case .photo: open = .photo
            case nil: break
            }
        }
        .onDisappear { searching?.cancel() }
    }

    private var typed: String { text.trimmingCharacters(in: .whitespaces) }
    /// Back to the list after a food was added on its own page.
    private func back() { open = nil }
    private func matches(_ words: String?...) -> Bool { typed.isEmpty || words.contains { ($0 ?? "").localizedStandardContains(typed) } }

    private var mealMenu: some View {
        Menu {
            Picker("Meal", selection: $meal) { ForEach(Meal.allCases) { Text($0.title).tag($0) } }
        } label: {
            HStack(spacing: 5) {
                Text(meal.title)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.headline).foregroundStyle(.accent)
        }
        .accessibilityLabel("Meal").accessibilityValue(meal.title)
    }
    private var ways: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { wayTiles }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) { wayTiles }
        }
    }
    @ViewBuilder private var wayTiles: some View {
        way("Barcode", "barcode.viewfinder") { isScanning = true }
        way("Describe", "text.bubble") { open = .describe(typed, asksAtOnce: false) }
        way("Meal scan", "camera.viewfinder") { open = .photo }
        way("Quick add", "square.and.pencil") { open = .byHand(typed) }
    }
    private func way(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3)
                Text(name).font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(TileStyle())
    }
    private var dock: some View {
        HStack {
            dockButton("Water", "drop", .water)
            if !kitchen.diary.log.goals.values.hidesWeight { dockButton("Weight", "scalemass", .weight) }
            dockButton("Exercise", "flame", .exercise)
        }
        .padding(.vertical, 4)
        // Nearly solid, so the foods behind it don’t show through the words.
        .background(Color.card.opacity(0.94), in: .capsule).shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .padding(.horizontal, 16).padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
    private func dockButton(_ name: String, _ symbol: String, _ choice: Habit) -> some View {
        Button { habit = choice } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.body)
                Text(name).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Log \(name.lowercased())")
    }

    // The lists --------------------------------------------------------------
    @ViewBuilder private var recents: some View {
        let foods = sorted(history.filter { matches($0.name, $0.brand) }).prefix(typed.isEmpty ? 40 : 5)
        if !foods.isEmpty {
            HStack {
                Text(sort == .recent || !typed.isEmpty ? "Recently logged" : sort == .often ? "Logged most often" : "Logged before").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if typed.isEmpty {
                    Menu("Sort", systemImage: "slider.horizontal.3") { Picker("Sort by", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } } }
                        .labelStyle(.iconOnly).foregroundStyle(Color.primary).frame(width: 44, height: 44).background(.card, in: .circle)
                }
            }
            .onPage()
            ForEach(Array(foods), id: \.key) { again($0) }
        } else if typed.isEmpty { Text("Foods you log show up here, to add again in one tap.").foregroundStyle(.muted) }
    }
    private func sorted(_ foods: [LoggedFood]) -> [LoggedFood] {
        switch sort {
        case .recent: return foods
        case .name: return foods.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .often:
            let counts = kitchen.diary.foodCounts
            // Equal counts keep the newest first.
            return foods.enumerated().sorted { (counts[$0.element.key] ?? 0, -$0.offset) > (counts[$1.element.key] ?? 0, -$1.offset) }.map(\.element)
        }
    }
    private func again(_ food: LoggedFood) -> some View {
        FoodRow(name: food.name, detail: food.summary, isAdded: isAdded(food.key), open: { open = .again(food) }) { add([food], food.key) }
    }
    @ViewBuilder private var pastMeals: some View {
        let shown = meals.filter { matches($0.title) }
        ForEach(shown) { past in
            FoodRow(name: past.title, detail: "\(past.amounts[.calories].map(Nutrient.calories.text) ?? "–") cal, \(past.meal.name.lowercased()), \(past.day.title)", isAdded: isAdded(past.id)) { add(past.foods, past.id) }
        }
        if shown.isEmpty { Text(meals.isEmpty ? "Meals with two or more foods show up here once you’ve logged them." : "No meal like that.").foregroundStyle(.muted) }
    }
    @ViewBuilder private func recipeRows(limit: Int, title: String?) -> some View {
        let found = typed.isEmpty || typed.count >= 2 ? Array(RecipeSearch(text: typed).results(in: kitchen.library).prefix(limit)) : []
        if !found.isEmpty, let title { Text(title).font(.headline).onPage().accessibilityAddTraits(.isHeader) }
        ForEach(found) { recipe in
            let calories = recipe.nutrition?.calories
            FoodRow(name: recipe.title, detail: "\(calories.map { "\(Nutrient.calories.text($0)) cal" } ?? "Calories not worked out"), 1 serving, your recipe", isAdded: isAdded(recipe.id), open: { open = .recipe(recipe.id) }) {
                // Without calories the person decides first.
                if calories == nil { open = .recipe(recipe.id) } else { add([recipe.logged(servings: 1, meal: meal)], recipe.id) }
            }
        }
        if found.isEmpty, title == nil { Text(typed.isEmpty ? "No recipes yet." : "No recipe like that.").foregroundStyle(.muted) }
    }
    @ViewBuilder private var myFoods: some View {
        let shown = history.filter { $0.foodID == nil && $0.recipeID == nil && matches($0.name, $0.brand) }
        Button("Create a food", systemImage: "plus") { open = .byHand(typed) }
        ForEach(shown, id: \.key) { again($0) }
        if shown.isEmpty { Text("Foods you type in or describe to Claude show up here.").foregroundStyle(.muted) }
    }
    @ViewBuilder private var foods: some View {
        if searching != nil {
            HStack { Spacer(); ProgressView("Looking for foods…"); Spacer() }
        } else if let results {
            Text("Foods").font(.headline).onPage().accessibilityAddTraits(.isHeader)
            ForEach(results) { food in
                let portion = food.portions.first ?? food.choices[0], logged = food.logged(portion, count: 1, meal: meal)
                FoodRow(name: food.name, detail: logged.summary, isAdded: isAdded(food.id), open: { open = .food(food) }) {
                    // Drinks have a choice of their own: whether they count as water.
                    if food.basis == .ml { open = .food(food) } else { add([logged], food.id) }
                }
            }
            if results.isEmpty { Text("No foods found.").foregroundStyle(.muted) }
            if typed.count >= 3 {
                VStack(alignment: .leading, spacing: 4) {
                    Button(results.isEmpty ? "Ask Claude about “\(typed)”" : "Not here? Ask Claude", systemImage: "text.bubble") { open = .describe(typed, asksAtOnce: true) }
                    Text("Claude, made by Anthropic, gets only the words you typed.").font(.footnote).foregroundStyle(.muted)
                }
            }
        } else if typed.count >= 2 {
            Button("Search foods for “\(typed)”", systemImage: "magnifyingglass", action: search)
        }
    }

    // Adding -----------------------------------------------------------------
    private func isAdded(_ key: String) -> Bool { added[spot(key)] != nil }
    /// The same food can go into two meals in one visit.
    private func spot(_ key: String) -> String { meal.rawValue + " " + key }
    /// The + adds, and the check it turns into takes it back.
    private func add(_ foods: [LoggedFood], _ key: String) {
        if let entries = added.removeValue(forKey: spot(key)) { kitchen.diary.remove(entries) }
        else { added[spot(key)] = kitchen.diary.copy(foods, to: meal, on: day) }
    }

    private func stopSearching() {
        searching?.cancel()
        (searching, results, problem) = (nil, nil, nil)
    }
    private func search() {
        guard typed.count >= 2 else { return }
        stopSearching()
        tab = .history
        let words = typed
        searching = Task {
            let answer: Result<[Food], any Error>
            do { answer = .success(try await kitchen.server.searchFoods(words)) } catch { answer = .failure(error) }
            guard !Task.isCancelled else { return }
            searching = nil
            switch answer {
            case .success(let foods): results = foods
            case .failure(let error): problem = (error as? ServerError)?.message ?? ServerError.offline.message
            }
        }
    }
    private func found(_ food: Food?) {
        isScanning = false
        open = food.map(Destination.food) ?? .byHand("")
    }
}

private struct FoodRow: View {
    let name: String, detail: String, isAdded: Bool
    /// Opens its page, when it has one.
    var open: (() -> Void)?
    let add: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let open { Button(action: open) { words }.buttonStyle(.plain).accessibilityHint("Opens it to change how much") }
            else { words.accessibilityElement(children: .combine) }
            Button(action: add) {
                Image(systemName: isAdded ? "checkmark" : "plus").font(.body.weight(.semibold)).foregroundStyle(isAdded ? Color.white : Color.accent)
                    .frame(width: 36, height: 36).background(isAdded ? Color.action : Color.paper, in: .circle)
                    .frame(width: 44, height: 44).contentShape(.rect)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isAdded ? "Added \(name)" : "Add \(name)").accessibilityHint(isAdded ? "Takes it back" : "")
        }
        .listRowSeparator(.hidden)
        .sensoryFeedback(.success, trigger: isAdded) { _, new in new }
    }
    private var words: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(3)
                Text(detail).font(.footnote).foregroundStyle(.muted)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}

/// For food without a listing: the numbers from the package, or just the calories.
struct TypedFoodScreen: View {
    let day: Day, old: LogEntry?
    let done: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var name: String
    @State private var meal: Meal
    @State private var calories: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?

    init(name: String, day: Day, meal: Meal, done: @escaping () -> Void) {
        (self.day, old, self.done) = (day, nil, done)
        _name = State(initialValue: name)
        _meal = State(initialValue: meal)
    }
    init(changing entry: LogEntry, _ food: LoggedFood, done: @escaping () -> Void) {
        (day, old, self.done) = (entry.day, entry, done)
        _name = State(initialValue: food.name)
        _meal = State(initialValue: food.meal)
        _calories = State(initialValue: food.amounts[.calories])
        _protein = State(initialValue: food.amounts[.protein])
        _carbs = State(initialValue: food.amounts[.carbs])
        _fat = State(initialValue: food.amounts[.fat])
    }

    var body: some View {
        Form {
            Section {
                TextField("What was it?", text: $name)
                MealPicker(meal: $meal)
            }
            Section {
                NumberField("Calories", value: $calories)
                NumberField("Protein", value: $protein, unit: "g")
                NumberField("Carbs", value: $carbs, unit: "g")
                NumberField("Fat", value: $fat, unit: "g")
            } footer: { Text("For the amount you ate. Leave out anything you don’t know.") }
            Button(old == nil ? "Add to \(meal.rawValue)" : "Save", action: save).wideAction().disabled(calories == nil)
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle(old == nil ? "Quick add" : "Change calories")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func save() {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        // Starts from the saved amounts, so details this screen doesn't show aren't lost.
        var food = old?.food ?? LoggedFood(name: "", meal: meal, amounts: Amounts(), loggedAt: .now)
        food.name = name.isEmpty ? meal.name : name
        food.meal = meal
        food.amounts[.calories] = calories
        food.amounts[.protein] = protein
        food.amounts[.carbs] = carbs
        food.amounts[.fat] = fat
        kitchen.diary.save(.food(food), on: day, replacing: old)
        done()
    }
}

/// The one main action of a form, across its full width.
struct WideButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
            .foregroundStyle(.white).background(.action, in: .rect(cornerRadius: 14))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}
extension View {
    /// For the main button of a form or list, which sits on the page instead of in a row.
    func wideAction() -> some View { buttonStyle(WideButtonStyle()).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
}

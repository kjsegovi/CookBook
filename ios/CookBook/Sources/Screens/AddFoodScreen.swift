import SwiftUI

/// Finds a food by name, barcode, recipe, or what was logged before.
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
    @State private var results: [Food]?
    @State private var searching: Task<Void, Never>?
    @State private var problem: String?
    @State private var open: Destination?
    @State private var isScanning = false

    private enum Destination: Hashable { case food(Food), recipe(String), again(LoggedFood), byHand(String), photo, describe(String, asksAtOnce: Bool) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    MealPicker(meal: $meal)
                    Button("Scan a barcode", systemImage: "barcode.viewfinder") { isScanning = true }
                    Button("Photo of your meal", systemImage: "camera") { open = .photo }
                    Button("Describe your food", systemImage: "text.bubble") { open = .describe(typed, asksAtOnce: false) }
                    Button("Add calories yourself", systemImage: "square.and.pencil") { open = .byHand(typed) }
                }
                if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
                recents
                recipes
                foods
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle(day == .today ? "Add to today" : "Add to \(day.title)")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Food, brand or recipe")
            .searchFocused($isSearching)
            .onSubmit(of: .search, search)
            .onChange(of: text) { stopSearching() }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .navigationDestination(item: $open) { destination in
                switch destination {
                case .food(let food): FoodAmountScreen(food: food, day: day, meal: meal, done: { dismiss() })
                case .recipe(let id): if let recipe = kitchen.library.byID[id] { LogRecipeScreen(recipe: recipe, day: day, meal: meal, done: { dismiss() }) }
                case .again(let food): AgainScreen(food: food, day: day, meal: meal, done: { dismiss() })
                case .photo: MealPhotoScreen(day: day, meal: meal, server: kitchen.server, done: { dismiss() })
                case .describe(let words, let asksAtOnce): DescribeFoodScreen(words, asksAtOnce: asksAtOnce, day: day, meal: meal, server: kitchen.server, done: { dismiss() })
                case .byHand(let name): TypedFoodScreen(name: name, day: day, meal: meal, done: { dismiss() })
                }
            }
            .fullScreenCover(isPresented: $isScanning) { BarcodeScreen(found: found, cancel: { isScanning = false }) }
        }
        .onAppear {
            guard !hasStarted else { return }
            hasStarted = true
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

    @ViewBuilder private var recents: some View {
        let foods = kitchen.diary.recentFoods(limit: 200).filter { typed.isEmpty || $0.name.localizedStandardContains(typed) || ($0.brand ?? "").localizedStandardContains(typed) }.prefix(typed.isEmpty ? 20 : 5)
        if !foods.isEmpty {
            Section("You’ve logged before") {
                ForEach(Array(foods), id: \.self) { food in
                    FoodRow(name: food.name, detail: [food.brand, food.portionText].compactMap(\.self).joined(separator: ", "), calories: food.amounts[.calories], open: { open = .again(food) }) {
                        kitchen.diary.save(.food(food.now(meal)), on: day)
                        dismiss()
                    }
                }
            }
        }
    }
    @ViewBuilder private var recipes: some View {
        if typed.count >= 2 {
            let found = RecipeSearch(text: typed).results(in: kitchen.library).prefix(5)
            if !found.isEmpty {
                Section("From your recipes") {
                    ForEach(found) { recipe in
                        FoodRow(name: recipe.title, detail: "1 serving", calories: recipe.nutrition?.calories, open: { open = .recipe(recipe.id) })
                    }
                }
            }
        }
    }
    @ViewBuilder private var foods: some View {
        if searching != nil {
            HStack { Spacer(); ProgressView("Looking for foods…"); Spacer() }
        } else if let results {
            Section {
                ForEach(results) { food in
                    let portion = food.portions.first ?? food.choices[0]
                    FoodRow(name: food.name, detail: [food.brand.isEmpty ? nil : food.brand, portion.label].compactMap(\.self).joined(separator: ", "),
                            calories: food.amounts(portion.quantity)[.calories], open: { open = .food(food) })
                }
                if results.isEmpty { Text("No foods found.").foregroundStyle(.muted) }
                if typed.count >= 3 { Button(results.isEmpty ? "Ask Claude about “\(typed)”" : "Not here? Ask Claude", systemImage: "text.bubble") { open = .describe(typed, asksAtOnce: true) } }
            } header: { Text("Foods") } footer: { Text("Claude, made by Anthropic, gets only the words you typed.") }
        } else if typed.count >= 2 {
            Button("Search foods for “\(typed)”", systemImage: "magnifyingglass", action: search)
        }
    }

    private func stopSearching() {
        searching?.cancel()
        (searching, results, problem) = (nil, nil, nil)
    }
    private func search() {
        guard typed.count >= 2 else { return }
        stopSearching()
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
    let name: String, detail: String, calories: Double?
    let open: () -> Void
    /// Logs it straight away, in the same amount as last time.
    var add: (() -> Void)?

    var body: some View {
        HStack {
            Button(action: open) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                        if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.muted) }
                    }
                    Spacer(minLength: 8)
                    Text(calories.map(Nutrient.calories.text) ?? "Not known").fontWeight(.semibold).foregroundStyle(calories == nil ? Color.muted : Color.primary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            if let add {
                Button("Add \(name)", systemImage: "plus.circle.fill", action: add).labelStyle(.iconOnly).imageScale(.large).buttonStyle(.borderless)
            }
        }
    }
}

private extension LoggedFood {
    /// The same food, eaten now.
    func now(_ meal: Meal) -> LoggedFood {
        var food = self
        food.meal = meal
        food.loggedAt = .now
        return food
    }
}

/// How much of a food was eaten.
private struct FoodAmountScreen: View {
    @State var food: Food
    let day: Day
    @State var meal: Meal
    let done: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var portion: Food.Portion
    @State private var count: Double? = 1
    @State private var isDrink: Bool
    @State private var countsAsWater = false

    init(food: Food, day: Day, meal: Meal, done: @escaping () -> Void) {
        self.day = day
        self.done = done
        _food = State(initialValue: food)
        _meal = State(initialValue: meal)
        _portion = State(initialValue: food.choices[0])
        _isDrink = State(initialValue: food.basis == .ml)
    }
    private var quantity: Double { portion.quantity * (count ?? 0) }
    private var canSave: Bool { quantity > 0 && quantity <= 20_000 }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(food.name).font(.heading(.title2)).accessibilityAddTraits(.isHeader)
                    if !food.brand.isEmpty { Text(food.brand).foregroundStyle(.muted) }
                }
                AmountSummary(amounts: food.amounts(quantity)).padding(.vertical, 4)
            }
            Section {
                NumberField("How many", value: $count)
                Picker("Measure", selection: $portion) { ForEach(food.choices, id: \.self) { Text($0.label).tag($0) } }
                if isDrink { Toggle("Count toward water", isOn: $countsAsWater) } else { MealPicker(meal: $meal) }
                if food.basis == .ml { Toggle("This is a drink", isOn: $isDrink) }
            } footer: {
                Text(food.isFromVolunteers ? "From Open Food Facts, which volunteers fill in. Check it against the package." : "From USDA FoodData Central.")
            }
            Button(isDrink ? "Add drink" : "Add to \(meal.rawValue)", action: save).wideAction().disabled(!canSave)
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("How much?")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Search results list few measures; the full record knows "1 cup" and "1 large".
            guard !food.isFromVolunteers, let full = try? await kitchen.server.fullFood(food.id), !full.portions.isEmpty else { return }
            let known = Set(food.portions.map(\.label))
            food.portions += full.portions.filter { !known.contains($0.label) }
        }
    }
    private func save() {
        guard let count, canSave else { return }
        if isDrink {
            let drink = LoggedDrink(name: food.name, milliliters: quantity, countsAsWater: countsAsWater, amounts: food.amounts(quantity), loggedAt: .now)
            kitchen.diary.save(.drink(drink), on: day)
        } else { kitchen.diary.save(.food(food.logged(portion, count: count, meal: meal)), on: day) }
        done()
    }
}

/// Something logged before, in the same or another amount.
private struct AgainScreen: View {
    let food: LoggedFood, day: Day
    @State var meal: Meal
    let done: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var count: Double?

    init(food: LoggedFood, day: Day, meal: Meal, done: @escaping () -> Void) {
        (self.food, self.day, self.done) = (food, day, done)
        _meal = State(initialValue: meal)
        _count = State(initialValue: food.count)
    }
    private var changed: LoggedFood { count.map(food.with(count:)) ?? food }

    var body: some View {
        Form {
            Section {
                Text(food.name).font(.heading(.title2)).accessibilityAddTraits(.isHeader)
                AmountSummary(amounts: changed.amounts).padding(.vertical, 4)
            }
            Section {
                if let portion = food.portion { NumberField("How many", value: $count, unit: "× " + portion) }
                MealPicker(meal: $meal)
            }
            Button("Add to \(meal.rawValue)") {
                kitchen.diary.save(.food(changed.now(meal)), on: day)
                done()
            }
            .wideAction()
            .disabled(food.count != nil && (count ?? 0) <= 0)
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("How much?")
        .navigationBarTitleDisplayMode(.inline)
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
        .navigationTitle(old == nil ? "Add calories yourself" : "Change calories")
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
            .foregroundStyle(.paper).background(.accent, in: .rect(cornerRadius: 14))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}
extension View {
    /// For the main button of a form or list, which sits on the page instead of in a row.
    func wideAction() -> some View { buttonStyle(WideButtonStyle()).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
}

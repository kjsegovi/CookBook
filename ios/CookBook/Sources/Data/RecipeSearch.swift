import Foundation

/// The library's search, filters and sorting. Same rules as the website.
struct RecipeSearch: Equatable, Sendable {
    enum Collection: String, CaseIterable, Identifiable { case all = "All recipes", wantToTry = "Want to try", favorites = "Favorites", cooked = "Tried and cooked"; var id: Self { self } }
    enum Sort: String, CaseIterable, Identifiable { case recent = "Recently added", title = "A to Z", rating = "Highest rated", time = "Cooking time"; var id: Self { self } }

    var text = ""
    var category = ""
    var collection = Collection.all
    var minimumRating = 0
    var maximumMinutes = 0
    var sort = Sort.recent

    var hasFilters: Bool { !category.isEmpty || collection != .all || minimumRating > 0 || maximumMinutes > 0 }
    mutating func clearFilters() { category = ""; collection = .all; minimumRating = 0; maximumMinutes = 0 }

    func results(in library: RecipeLibrary) -> [Recipe] {
        let wanted = Self.searchable(text.trimmingCharacters(in: .whitespaces))
        let found = library.recipes.filter { recipe in
            (wanted.isEmpty || library.searchText[recipe.id]?.contains(wanted) == true)
                && (category.isEmpty || recipe.categories.contains { $0 == category || $0.hasPrefix(category + " / ") })
                && recipe.rating >= minimumRating
                && (maximumMinutes == 0 || (recipe.totalMinutes > 0 && recipe.totalMinutes <= Double(maximumMinutes)))
                && matchesCollection(recipe, library)
        }
        func byTitle(_ a: Recipe, _ b: Recipe) -> Bool { a.title.localizedStandardCompare(b.title) == .orderedAscending }
        return switch sort {
        case .recent: found.sorted { $0.createdAt > $1.createdAt }
        case .title: found.sorted(by: byTitle)
        case .rating: found.sorted { $0.rating == $1.rating ? byTitle($0, $1) : $0.rating > $1.rating }
        case .time: found.sorted { $0.totalMinutes == $1.totalMinutes ? byTitle($0, $1) : $0.totalMinutes < $1.totalMinutes }
        }
    }
    private func matchesCollection(_ recipe: Recipe, _ library: RecipeLibrary) -> Bool {
        switch collection {
        case .all: true
        case .wantToTry: recipe.wantToTry
        case .favorites: recipe.favorite
        case .cooked: library.cookedIDs.contains(recipe.id)
        }
    }
    static func searchable(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}

/// The recipes plus everything worked out from them once, so typing in search stays quick.
struct RecipeLibrary: Equatable, Sendable {
    let recipes: [Recipe]
    let batches: [CookedBatch]
    /// The shared week plan, pantry and groceries.
    let plan: [PlannedMeal], pantry: [PantryItem], shopping: [ShoppingItem]
    let byID: [String: Recipe]
    let searchText: [String: String]
    let cookedIDs: Set<String>
    /// Every category, including the parents of nested ones ("Dinner" for "Dinner / Pasta").
    let categories: [String]

    init(recipes: [Recipe] = [], batches: [CookedBatch] = [], plan: [PlannedMeal] = [], pantry: [PantryItem] = [], shopping: [ShoppingItem] = []) {
        (self.plan, self.pantry, self.shopping) = (plan, pantry, shopping)
        self.recipes = recipes
        self.batches = batches
        byID = Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        searchText = byID.mapValues { recipe in
            RecipeSearch.searchable(([recipe.title, recipe.description] + recipe.ingredients.map(\.name) + recipe.tags).joined(separator: " "))
        }
        cookedIDs = Set(batches.map(\.recipeId))
        var names = Set<String>()
        for category in recipes.flatMap(\.categories) {
            let parts = category.components(separatedBy: " / ")
            for end in parts.indices { names.insert(parts[...end].joined(separator: " / ")) }
        }
        categories = names.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    func history(of id: String) -> [CookedBatch] { batches.filter { $0.recipeId == id }.sorted { $0.preparedAt > $1.preparedAt } }
}

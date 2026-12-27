import Foundation

/// A recipe being written or checked, as plain text a person can edit.
struct RecipeDraft: Equatable, Sendable {
    var recipe: Recipe
    /// Set while the server keeps it as a draft, as it does for links.
    var draftID: String?
    var warnings: [String] = []
    /// What the page or video said, for finishing by hand.
    var source = ""

    var title: String, category: String, servings: Double?, prepMinutes: Double?, cookMinutes: Double?
    var ingredients: String, steps: String, notes: String
    var calories: Double?, protein: Double?

    init(_ recipe: Recipe, draftID: String? = nil, warnings: [String] = [], source: String = "") {
        (self.recipe, self.draftID, self.warnings, self.source) = (recipe, draftID, warnings, source)
        title = recipe.title
        category = recipe.categories.first ?? ""
        servings = recipe.servings
        prepMinutes = recipe.prepMinutes > 0 ? recipe.prepMinutes : nil
        cookMinutes = recipe.cookMinutes > 0 ? recipe.cookMinutes : nil
        ingredients = recipe.ingredients.map(Self.line).joined(separator: "\n")
        steps = recipe.steps.map(Self.oneLine).joined(separator: "\n")
        notes = recipe.notes
        (calories, protein) = (recipe.nutrition?.calories, recipe.nutrition?.protein)
    }
    /// An empty page. A link that couldn't be read is kept with it.
    static func blank(link: String = "", category: String = "Entrées") -> RecipeDraft {
        RecipeDraft(Recipe(id: UUID().uuidString.lowercased(), title: "", description: "", servings: 2, prepMinutes: 0, cookMinutes: 0, categories: [category], tags: [], favorite: false, wantToTry: true,
                           rating: 0, images: [], sourceUrl: link, author: "", ingredients: [], steps: [], notes: "", createdAt: Date.now.ISO8601Format(), related: [], nutrition: nil))
    }

    var canSave: Bool { !Self.blankTrimmed(title).isEmpty && !Self.lines(ingredients).isEmpty && !Self.lines(steps).isEmpty && (servings ?? 0) > 0 }
    /// Lines the server hasn't split into an amount, a unit and a name yet.
    var newLines: [String] {
        let known = Set(recipe.ingredients.map(Self.line))
        return Self.lines(ingredients).filter { !known.contains($0) }
    }
    /// The finished recipe. An ingredient nobody touched keeps its details.
    func finished(parsed: [Recipe.Ingredient]) -> Recipe {
        var known = Dictionary(grouping: recipe.ingredients, by: Self.line), new = parsed[...], recipe = recipe
        recipe.ingredients = Self.lines(ingredients).compactMap { line in
            if known[line]?.isEmpty == false { return known[line]?.removeFirst() }
            if self.recipe.ingredients.contains(where: { Self.line($0) == line }) { return self.recipe.ingredients.first { Self.line($0) == line }.map { var again = $0; again.id = UUID().uuidString.lowercased(); return again } }
            return new.popFirst()
        }
        recipe.title = Self.blankTrimmed(title)
        recipe.categories = category.isEmpty ? recipe.categories : [category] + recipe.categories.dropFirst().filter { $0 != category }
        recipe.servings = servings ?? recipe.servings
        (recipe.prepMinutes, recipe.cookMinutes) = (prepMinutes ?? 0, cookMinutes ?? 0)
        recipe.steps = Self.lines(steps)
        recipe.notes = notes
        if calories != recipe.nutrition?.calories || protein != recipe.nutrition?.protein {
            var nutrition = recipe.nutrition ?? Recipe.Nutrition()
            (nutrition.calories, nutrition.protein) = (calories, protein)
            recipe.nutrition = nutrition
        }
        return recipe
    }
    /// Fills in what Claude read from a video's words. Anything already written stays.
    mutating func fill(_ read: ReadRecipe) {
        if title.isEmpty { title = read.title }
        if Self.lines(ingredients).isEmpty {
            recipe.ingredients = read.ingredients
            ingredients = read.ingredients.map(Self.line).joined(separator: "\n")
        }
        if Self.lines(steps).isEmpty { steps = read.steps.map(Self.oneLine).joined(separator: "\n") }
        servings = read.servings
        if prepMinutes == nil, read.prepMinutes > 0 { prepMinutes = read.prepMinutes }
        if cookMinutes == nil, read.cookMinutes > 0 { cookMinutes = read.cookMinutes }
        warnings = read.missing
    }

    private static func line(_ item: Recipe.Ingredient) -> String {
        if !item.raw.isEmpty { return oneLine(item.raw) }
        let amount = item.amount.map { $0.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
        return oneLine([amount, item.unit, item.name].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " ") + (item.note.isEmpty ? "" : ", " + item.note))
    }
    private static func oneLine(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private static func lines(_ text: String) -> [String] { text.split(whereSeparator: \.isNewline).map { oneLine(String($0)) }.filter { !$0.isEmpty } }
    private static func blankTrimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// What Claude read out of a video's description or pasted text.
struct ReadRecipe: Decodable, Equatable, Sendable {
    var title: String, servings: Double, prepMinutes: Double, cookMinutes: Double, ingredients: [Recipe.Ingredient], steps: [String], missing: [String]
}

extension CookbookServer {
    /// Reads a page or video and keeps it as a draft in the shared cookbook, like the website does. The same id never makes two.
    @concurrent func openLink(_ link: String, id: String) async throws -> RecipeDraft {
        struct Draft: Decodable { let id: String, recipe: Recipe, text: String?, warnings: [String]? }
        struct Answer: Decodable { struct State: Decodable { let drafts: [Draft] }; let state: State, draftId: String }
        let answer = try await planner("import", ["url": link, "id": id], Answer.self, timeout: 60)
        guard let draft = answer.state.drafts.first(where: { $0.id == answer.draftId }) else { throw ServerError.explained("This draft was already saved or removed. Close this and try again.") }
        return RecipeDraft(draft.recipe, draftID: draft.id, warnings: draft.warnings ?? [], source: draft.text ?? "")
    }
    /// Claude turns a video's words or pasted text into a recipe. Only that text is sent.
    func readRecipe(_ text: String) async throws -> ReadRecipe { try await planner("recipes/read", ["text": text], ReadRecipe.self, timeout: 90) }
    func parse(_ lines: [String]) async throws -> [Recipe.Ingredient] {
        struct Answer: Decodable { let ingredients: [Recipe.Ingredient] }
        return lines.isEmpty ? [] : try await planner("recipes/parse", ["lines": lines], Answer.self).ingredients
    }
}
extension Kitchen {
    /// Saves a new recipe for everyone at home and returns it as the cookbook now has it.
    func save(_ draft: RecipeDraft) async throws -> Recipe {
        let recipe = draft.finished(parsed: try await server.parse(draft.newLines))
        // The recipe's own id, so trying again after a lost answer can't add it twice.
        try await server.command("recipe.save", recipe)
        await catchUp()
        return library.byID[recipe.id] ?? recipe
    }
}

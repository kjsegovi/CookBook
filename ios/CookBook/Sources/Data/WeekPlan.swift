import Foundation

/// A good dinner from the recipes at home, and why.
struct DinnerChoice: Codable, Equatable, Identifiable, Sendable {
    var recipeId: String, title: String, image: String, calories: Double?, protein: Double?
    var estimated: Bool, cookedBefore: Bool, missing: Int, why: String
    var id: String { recipeId }
}
/// A recipe Claude found for the week, whole. It isn't in the cookbook until the plan is used.
struct NewRecipe: Codable, Equatable, Sendable {
    var slot: String, recipe: Recipe, from: String, source: String, why: String
    var isVideo: Bool { source != "site" }
}
/// What the server suggests. Nothing here is on the plan yet.
struct WeekSuggestion: Codable, Equatable, Sendable {
    struct Dinner: Codable, Equatable, Identifiable, Sendable {
        var date: Day, slot: String, kind: String, choice: DinnerChoice
        /// Set for a leftover: portions already cooked, or an earlier meal of the same kind in this list.
        var batchId: String?, leftoverOf: Day?
        var cookServings: Double, eatServings: Double, swaps: [DinnerChoice]
        var id: String { date.text + slot }
        var isLeftover: Bool { kind == "leftover" }
        /// Something to cook on an open day.
        init(date: Day, slot: String, choice: DinnerChoice, cookServings: Double, eatServings: Double) {
            (self.date, self.slot, kind, self.choice) = (date, slot, "cook", choice)
            (self.cookServings, self.eatServings, swaps) = (cookServings, eatServings, [])
        }
        private enum Keys: CodingKey { case date, slot, kind, batchId, leftoverOf, cookServings, eatServings, swaps }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            choice = try DinnerChoice(from: decoder)
            date = try c.decode(Day.self, forKey: .date); kind = try c.decode(String.self, forKey: .kind)
            slot = try c.decodeIfPresent(String.self, forKey: .slot) ?? "Dinner"
            batchId = try c.decodeIfPresent(String.self, forKey: .batchId); leftoverOf = try c.decodeIfPresent(Day.self, forKey: .leftoverOf)
            cookServings = try c.decode(Double.self, forKey: .cookServings); eatServings = try c.decode(Double.self, forKey: .eatServings)
            swaps = try c.decode([DinnerChoice].self, forKey: .swaps)
        }
        func encode(to encoder: Encoder) throws {
            try choice.encode(to: encoder)
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(date, forKey: .date); try c.encode(slot, forKey: .slot); try c.encode(kind, forKey: .kind)
            try c.encodeIfPresent(batchId, forKey: .batchId); try c.encodeIfPresent(leftoverOf, forKey: .leftoverOf)
            try c.encode(cookServings, forKey: .cookServings); try c.encode(eatServings, forKey: .eatServings); try c.encode(swaps, forKey: .swaps)
        }
    }
    /// A meal that was on the plan already.
    struct Taken: Codable, Equatable, Sendable { var date: Day, slot: String }
    var dinners: [Dinner], note: String
    var planned: [Taken]?
    /// New recipes in this set that aren't saved yet.
    var found: [NewRecipe]?

    func newRecipe(_ id: String) -> NewRecipe? { found?.first { $0.recipe.id == id } }
    /// Puts new recipes into the set: open meals first, then spread over the days in place of saved ones.
    /// A meal that differs from `start` was changed by the person and is left alone.
    mutating func add(_ new: [NewRecipe], over start: WeekSuggestion, slots: [String], servings: Double, period: PlanPeriod) {
        for slot in slots {
            var recipes = new.filter { $0.slot == slot }[...]
            let taken = Set((dinners + start.dinners).map(\.id) + (planned ?? []).map { $0.date.text + $0.slot })
            let open = (0..<period.days).map { period.from.adding($0) }.filter { !taken.contains($0.text + slot) }
            let cooked = dinners.filter { $0.slot == slot && !$0.isLeftover && newRecipe($0.choice.recipeId) == nil && start.dinners.contains($0) }.map(\.id)
            for day in open {
                guard let next = recipes.popFirst() else { break }
                found = (found ?? []) + [next]
                dinners.append(Dinner(date: day, slot: slot, choice: DinnerChoice(next), cookServings: max(next.recipe.servings, servings), eatServings: servings))
            }
            let count = min(recipes.count, cooked.count)
            for index in 0..<count {
                guard let next = recipes.popFirst() else { break }
                found = (found ?? []) + [next]
                swap(cooked[(2 * index + 1) * cooked.count / (2 * count)], to: DinnerChoice(next), recipeServings: next.recipe.servings)
            }
        }
        let order = { (dinner: Dinner) in dinner.date.text + String(PlanChoices.slotNames.firstIndex(of: dinner.slot) ?? 9) }
        dinners.sort { order($0) < order($1) }
    }

    /// Swaps still free to use: nothing else in this week has them.
    func swaps(for dinner: Dinner) -> [DinnerChoice] {
        let used = Set(dinners.map(\.choice.recipeId))
        return dinner.swaps.filter { !used.contains($0.recipeId) }
    }
    /// Puts another recipe on a day. Its leftovers follow when it makes enough, and go when it doesn't.
    mutating func swap(_ id: Dinner.ID, to choice: DinnerChoice, recipeServings: Double) {
        guard let index = dinners.firstIndex(where: { $0.id == id }) else { return }
        // Someone who swaps out leftovers cooks that day instead.
        let old = dinners[index].isLeftover ? nil : dinners[index].choice, eat = dinners[index].eatServings, cook = max(eat, recipeServings)
        let date = dinners[index].date, slot = dinners[index].slot
        (dinners[index].kind, dinners[index].batchId, dinners[index].leftoverOf) = ("cook", nil, nil)
        (dinners[index].choice, dinners[index].cookServings) = (choice, cook)
        dinners[index].swaps.removeAll { $0.recipeId == choice.recipeId || $0.recipeId == old?.recipeId }
        // The first pick can come back.
        if let old, old.recipeId != choice.recipeId { dinners[index].swaps.append(old) }
        var spare = cook - eat
        dinners.removeAll { dinner in
            guard dinner.leftoverOf == date, dinner.slot == slot else { return false }
            spare -= dinner.eatServings
            return spare < -0.000001
        }
        for later in dinners.indices where dinners[later].leftoverOf == date && dinners[later].slot == slot {
            dinners[later].choice = choice
            dinners[later].choice.why = "Leftovers from the day you cook it."
        }
    }
    /// Leaves a meal open, with any leftovers that would have come from it.
    mutating func skip(_ id: Dinner.ID) {
        guard let gone = dinners.first(where: { $0.id == id }) else { return }
        dinners.removeAll { $0.id == id || ($0.leftoverOf == gone.date && $0.slot == gone.slot) }
    }
    /// Drops days that passed, meals planned meanwhile and recipes that are gone.
    mutating func tidy(_ library: RecipeLibrary, today: Day) {
        let taken = Set(library.plan.map { $0.date + $0.slot })
        for dinner in dinners where dinner.date < today || taken.contains(dinner.id) || (library.byID[dinner.choice.recipeId] == nil && dinner.batchId == nil && newRecipe(dinner.choice.recipeId) == nil) { skip(dinner.id) }
        let batches = Dictionary(library.batches.map { ($0.id, $0.remaining) }, uniquingKeysWith: { _, last in last })
        dinners.removeAll { dinner in dinner.batchId.map { (batches[$0] ?? 0) <= 0 } ?? false }
        let new = Set((found ?? []).map(\.recipe.id))
        for index in dinners.indices { dinners[index].swaps.removeAll { library.byID[$0.recipeId] == nil && !new.contains($0.recipeId) } }
    }

    struct Meal: Encodable, Equatable, Sendable {
        let date: Day, slot: String, kind: String, recipeId: String, batchId: String?, leftoverOf: Day?, cookServings: Double, eatServings: Double
    }
    var meals: [Meal] {
        dinners.map { Meal(date: $0.date, slot: $0.slot, kind: $0.kind, recipeId: $0.choice.recipeId, batchId: $0.batchId, leftoverOf: $0.leftoverOf, cookServings: $0.cookServings, eatServings: $0.eatServings) }
    }
}
extension DinnerChoice {
    /// A recipe the person picked themselves.
    init(_ recipe: Recipe) {
        self.init(recipeId: recipe.id, title: recipe.title, image: recipe.images.first ?? "", calories: recipe.nutrition?.calories, protein: recipe.nutrition?.protein,
                  estimated: recipe.nutrition?.estimated ?? false, cookedBefore: false, missing: 0, why: "Your pick.")
    }
    init(_ new: NewRecipe) {
        self.init(new.recipe)
        why = new.why
    }
}

/// A recipe found on a website or in a video. It isn't in the cookbook until someone saves it.
struct RecipeIdea: Decodable, Hashable, Identifiable, Sendable {
    var url: String, title: String, from: String, why: String, isVideo: Bool
    var calories: Double?, protein: Double?, minutes: Double?
    var id: String { url }
    private enum Keys: CodingKey { case url, title, from, source, why, reason, author, calories, protein, minutes }
    /// Reads Claude's finds and the picks the website already collects.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        url = try c.decode(String.self, forKey: .url); title = try c.decode(String.self, forKey: .title)
        let source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        isVideo = source == "youtube" || source == "tiktok"
        let author = try c.decodeIfPresent(String.self, forKey: .author) ?? "", host = URL(string: url)?.host()?.replacing(/^www\./, with: "") ?? ""
        from = try c.decodeIfPresent(String.self, forKey: .from) ?? (author.isEmpty ? host : author)
        why = try c.decodeIfPresent(String.self, forKey: .why) ?? c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        calories = try c.decodeIfPresent(Double.self, forKey: .calories); protein = try c.decodeIfPresent(Double.self, forKey: .protein); minutes = try c.decodeIfPresent(Double.self, forKey: .minutes)
    }
}

private struct CommandInput<Payload: Encodable>: Encodable {
    let type: String, id: String, response = "delta", payload: Payload
    private enum CodingKeys: CodingKey { case type, id, response, payload }
}
extension CookbookServer {
    private struct WantedGoals: Encodable {
        let calories: Double?, caloriesAtMost: Double?, protein: Double?, carbs: Double?, fat: Double?, fiber: Double?, sodium: Double?
        init(_ goals: Goals) {
            (calories, caloriesAtMost, protein, carbs) = (goals[.calories], goals.caloriesAtMost, goals[.protein], goals[.carbs])
            (fat, fiber, sodium) = (goals[.fat], goals[.fiber], goals[.sodium])
        }
    }
    func suggestWeek(from day: Day, days: Int, goals: Goals, choices: PlanChoices) async throws -> WeekSuggestion {
        struct Input: Encodable { let from: Day, days: Int, goals: WantedGoals, slots: [String], avoid: [String], servings: Double }
        return try await planner("planner/suggest", Input(from: day, days: days, goals: WantedGoals(goals), slots: choices.slots, avoid: choices.avoid, servings: choices.servings), WeekSuggestion.self)
    }
    /// The best saved recipes for one meal, whatever is planned there now.
    func suggestRecipes(for slot: String, on day: Day, goals: Goals, choices: PlanChoices, except used: [String]) async throws -> [DinnerChoice] {
        struct Input: Encodable { let from: Day, days = 1, goals: WantedGoals, slots: [String], avoid: [String], exclude: [String], servings: Double, fresh = true; enum CodingKeys: CodingKey { case from, days, goals, slots, avoid, exclude, servings, fresh } }
        let week = try await planner("planner/suggest", Input(from: day, goals: WantedGoals(goals), slots: [slot], avoid: choices.avoid, exclude: used, servings: choices.servings), WeekSuggestion.self)
        return week.dinners.first.map { [$0.choice] + $0.swaps } ?? []
    }
    /// Claude looks for recipes on the web and on YouTube. It gets what one meal should hold and what to leave out.
    func findRecipes(for slot: String, goals: Goals, choices: PlanChoices, wish: String) async throws -> [RecipeIdea] {
        struct Wanted: Encodable { let calories: Double?, protein: Double? }
        struct Input: Encodable { let slot: String, goals: Wanted, avoid: [String], wish: String, tastes: String }
        struct Answer: Decodable { let ideas: [RecipeIdea] }
        return try await planner("planner/discover", Input(slot: slot, goals: Wanted(calories: goals[.calories], protein: goals[.protein]), avoid: choices.avoid, wish: wish, tastes: choices.tastes), Answer.self, timeout: 90).ideas
    }
    /// Claude finds new recipes for the week, and the server reads each one in full. Nothing is saved.
    func findWeek(goals: Goals, choices: PlanChoices, shown: [ShownRecipe]) async throws -> [NewRecipe] {
        struct Wanted: Encodable { let calories: Double?, protein: Double? }
        struct Input: Encodable { let slots: [String], count: Int, goals: Wanted, avoid: [String], tastes: String, shown: [ShownRecipe] }
        struct Answer: Decodable { let recipes: [NewRecipe] }
        return try await planner("planner/new-recipes", Input(slots: choices.slots, count: choices.newRecipes, goals: Wanted(calories: goals[.calories], protein: goals[.protein]), avoid: choices.avoid, tastes: choices.tastes, shown: shown), Answer.self, timeout: 150).recipes
    }
    /// Recipes and videos the cookbook already collects for "Recommended for you".
    func recommendations() async throws -> [RecipeIdea] {
        struct Answer: Decodable { let recommendations: [RecipeIdea] }
        return try await planner("recommendations/refresh", [String: String](), Answer.self, timeout: 40).recommendations
    }
    func planner<Answer: Decodable>(_ path: String, _ input: some Encodable, _ type: Answer.Type, timeout: TimeInterval = 20) async throws -> Answer {
        let data = try await post("functions/v1/cookbook/" + path, try JSONEncoder().encode(input), explains: true, timeout: timeout)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw ServerError.unreadable }
        return answer
    }
    static func explain(_ error: any Error) -> String { (error as? ServerError)?.message ?? ServerError.offline.message }
    /// One change to the shared cookbook. Sending the same id again never makes it twice.
    func command(_ type: String, id: String = UUID().uuidString, _ payload: some Encodable & Sendable) async throws {
        _ = try await post("functions/v1/cookbook/command", try JSONEncoder().encode(CommandInput(type: type, id: id, payload: payload)), explains: true)
    }
}
extension Kitchen {
    /// Makes one change for everyone at home, then reads it back. Returns what went wrong, if anything.
    func change(_ type: String, _ payload: some Encodable & Sendable) async -> String? {
        do { try await server.command(type, payload) } catch { return (error as? ServerError)?.message ?? ServerError.offline.message }
        await catchUp()
        return nil
    }
}

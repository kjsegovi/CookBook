import Foundation

/// A good dinner from the recipes at home, and why.
struct DinnerChoice: Codable, Equatable, Identifiable, Sendable {
    var recipeId: String, title: String, image: String, calories: Double?, protein: Double?
    var estimated: Bool, cookedBefore: Bool, missing: Int, why: String
    var id: String { recipeId }
}
/// What the server suggests. Nothing here is on the plan yet.
struct WeekSuggestion: Decodable, Equatable, Sendable {
    struct Dinner: Decodable, Equatable, Identifiable, Sendable {
        var date: Day, kind: String, choice: DinnerChoice
        /// Set for a leftover: portions already cooked, or an earlier dinner in this list.
        var batchId: String?, leftoverOf: Day?
        var cookServings: Double, eatServings: Double, swaps: [DinnerChoice]
        var id: Day { date }
        var isLeftover: Bool { kind == "leftover" }
        private enum Keys: CodingKey { case date, kind, batchId, leftoverOf, cookServings, eatServings, swaps }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            choice = try DinnerChoice(from: decoder)
            date = try c.decode(Day.self, forKey: .date); kind = try c.decode(String.self, forKey: .kind)
            batchId = try c.decodeIfPresent(String.self, forKey: .batchId); leftoverOf = try c.decodeIfPresent(Day.self, forKey: .leftoverOf)
            cookServings = try c.decode(Double.self, forKey: .cookServings); eatServings = try c.decode(Double.self, forKey: .eatServings)
            swaps = try c.decode([DinnerChoice].self, forKey: .swaps)
        }
    }
    var dinners: [Dinner], note: String

    /// Swaps still free to use: nothing else in this week has them.
    func swaps(for dinner: Dinner) -> [DinnerChoice] {
        let used = Set(dinners.map(\.choice.recipeId))
        return dinner.swaps.filter { !used.contains($0.recipeId) }
    }
    /// Puts another recipe on a day. Its leftovers follow when it makes enough, and go when it doesn't.
    mutating func swap(_ date: Day, to choice: DinnerChoice, recipeServings: Double) {
        guard let index = dinners.firstIndex(where: { $0.date == date }) else { return }
        // Someone who swaps out leftovers cooks that day instead.
        let old = dinners[index].isLeftover ? nil : dinners[index].choice, eat = dinners[index].eatServings, cook = max(eat, recipeServings)
        (dinners[index].kind, dinners[index].batchId, dinners[index].leftoverOf) = ("cook", nil, nil)
        (dinners[index].choice, dinners[index].cookServings) = (choice, cook)
        dinners[index].swaps.removeAll { $0.recipeId == choice.recipeId || $0.recipeId == old?.recipeId }
        // The first pick can come back.
        if let old { dinners[index].swaps.append(old) }
        var spare = cook - eat
        dinners.removeAll { dinner in
            guard dinner.leftoverOf == date else { return false }
            spare -= dinner.eatServings
            return spare < -0.000001
        }
        for later in dinners.indices where dinners[later].leftoverOf == date {
            dinners[later].choice = choice
            dinners[later].choice.why = "Leftovers from the day you cook it."
        }
    }
    /// Leaves a day open, with any leftovers that would have come from it.
    mutating func skip(_ date: Day) { dinners.removeAll { $0.date == date || $0.leftoverOf == date } }

    struct Meal: Encodable, Equatable, Sendable {
        let date: Day, slot = "Dinner", kind: String, recipeId: String, batchId: String?, leftoverOf: Day?, cookServings: Double, eatServings: Double
        private enum CodingKeys: CodingKey { case date, slot, kind, recipeId, batchId, leftoverOf, cookServings, eatServings }
    }
    var meals: [Meal] {
        dinners.map { Meal(date: $0.date, kind: $0.kind, recipeId: $0.choice.recipeId, batchId: $0.batchId, leftoverOf: $0.leftoverOf, cookServings: $0.cookServings, eatServings: $0.eatServings) }
    }
}

private struct CommandInput<Payload: Encodable>: Encodable {
    let type: String, id: String, response = "delta", payload: Payload
    private enum CodingKeys: CodingKey { case type, id, response, payload }
}
extension CookbookServer {
    func suggestWeek(from day: Day, days: Int, goals: Goals) async throws -> WeekSuggestion {
        struct Wanted: Encodable { let calories: Double?, caloriesAtMost: Double?, protein: Double? }
        struct Input: Encodable { let from: Day, days: Int, goals: Wanted }
        let input = Input(from: day, days: days, goals: Wanted(calories: goals[.calories], caloriesAtMost: goals.caloriesAtMost, protein: goals[.protein]))
        let data = try await post("functions/v1/cookbook/planner/suggest", try JSONEncoder().encode(input), explains: true)
        guard let answer = try? JSONDecoder().decode(WeekSuggestion.self, from: data) else { throw ServerError.unreadable }
        return answer
    }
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

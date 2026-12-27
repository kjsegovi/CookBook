import Foundation
import Testing
@testable import CookBook

struct GoalQuizTests {
    private func quiz(_ change: (inout GoalQuiz) -> Void = { _ in }) -> GoalQuiz {
        var quiz = GoalQuiz(aim: .keep, formula: .male, activity: .light, pace: .steady, age: 35, centimeters: 178, kilograms: 80)
        change(&quiz)
        return quiz
    }
    @Test func keepingWeightFollowsTheFormula() throws {
        let goals = try #require(quiz().result().goals)
        // (800 + 1112.5 - 175 + 5) × 1.375, to the nearest ten.
        #expect(goals[.calories] == 2400)
        #expect(goals[.protein] == 95 && goals[.fat] == 80)
        let sum = goals[.protein]! * 4 + goals[.carbs]! * 4 + goals[.fat]! * 9
        #expect(abs(sum - 2400) < 10, "the macros add up to the calories")
        #expect(goals[.fiber] == 34 && goals[.sodium] == 2300 && goals[.saturatedFat] == 26)
        #expect(goals[.iron] == 8 && goals[.magnesium] == 420 && goals[.potassium] == 3400)
        #expect(Nutrient.vitaminsAndMinerals.allSatisfy { goals[$0] != nil })
    }
    @Test func paceChangesTheCalories() throws {
        let slow = try #require(quiz { $0.aim = .lose; $0.pace = .slow }.result().goals?[.calories]), fast = try #require(quiz { $0.aim = .lose; $0.pace = .fast }.result().goals?[.calories])
        let gain = try #require(quiz { $0.aim = .gain }.result().goals?[.calories])
        #expect(slow == 2120 && fast == 1630 && gain == 2620)
    }
    @Test func goalsNeverGoVeryLow() throws {
        let small = quiz { $0.aim = .lose; $0.formula = .female; $0.activity = .sitting; $0.pace = .fast; $0.age = 45; $0.centimeters = 160; $0.kilograms = 62 }.result()
        #expect(small.goals?[.calories] == 1200 && small.notes.count == 1)
        let tiny = quiz { $0.aim = .lose; $0.formula = .female; $0.activity = .sitting; $0.pace = .fast; $0.age = 85; $0.centimeters = 145; $0.kilograms = 45 }.result()
        #expect(try #require(tiny.goals?[.calories]) > 900 && tiny.notes.count == 1, "never below what the body uses")
    }
    @Test func unhealthyGoalsKeepWeightSteady() throws {
        let steady = quiz().result().goals?[.calories]
        let low = quiz { $0.aim = .lose; $0.goalKilograms = 50 }.result()
        #expect(low.goals?[.calories] == steady && low.goals?.weightKilograms == nil && low.notes.count == 1)
        let thin = quiz { $0.aim = .lose; $0.kilograms = 55 }.result()
        #expect(thin.goals?[.calories] == quiz { $0.kilograms = 55 }.result().goals?[.calories] && thin.notes.count == 1)
        #expect(quiz { $0.aim = .lose; $0.goalKilograms = 74 }.result().goals?.weightKilograms == 74)
        #expect(quiz { $0.aim = .lose; $0.goalKilograms = 90 }.result().goals?.weightKilograms == nil)
    }
    @Test func somePeopleShouldAskADoctorInstead() {
        #expect(quiz { $0.age = 16 }.result().goals == nil && !quiz { $0.age = 16 }.result().notes.isEmpty)
        #expect(quiz { $0.formula = .female; $0.isPregnantOrNursing = true }.result().goals == nil)
        #expect(!quiz { $0.kilograms = nil }.isComplete && !quiz { $0.centimeters = 17 }.isComplete)
    }
    @Test func otherGoalsAreKept() {
        var old = Goals()
        (old.waterMilliliters, old.steps, old.hidesWeight, old.caloriesAtMost) = (2000, 8000, true, 2500)
        let goals = quiz().result(keeping: old).goals
        #expect(goals?.waterMilliliters == 2000 && goals?.steps == 8000 && goals?.hidesWeight == true && goals?.caloriesAtMost == nil)
    }
    @Test func waterIsSuggestedOnlyWhenThereIsNoGoal() {
        func cups(_ formula: GoalQuiz.Formula) -> Double? { quiz { $0.formula = formula }.result().goals?.waterMilliliters.map { ($0 / 236.588).rounded() } }
        #expect(cups(.female) == 9 && cups(.male) == 13 && cups(.between) == 11)
        #expect(Units(Locale(identifier: "en_US")).volume(quiz().drinks).rounded() == 104)
    }
    @Test func vitaminsFollowAge() {
        #expect(GoalQuiz.vitaminsAndMinerals(age: 30, .female)[.iron] == 18 && GoalQuiz.vitaminsAndMinerals(age: 51, .female)[.iron] == 8)
        #expect(GoalQuiz.vitaminsAndMinerals(age: 60, .female)[.calcium] == 1200 && GoalQuiz.vitaminsAndMinerals(age: 60, .male)[.calcium] == 1000 && GoalQuiz.vitaminsAndMinerals(age: 71, .male)[.calcium] == 1200)
        #expect(GoalQuiz.vitaminsAndMinerals(age: 30, .male)[.magnesium] == 400 && GoalQuiz.vitaminsAndMinerals(age: 80, .male)[.vitaminD] == 20)
    }
}

private actor Asked {
    private(set) var bodies: [[String: Any]] = []
    func note(_ data: Data?) { if let data, let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { bodies.append(body) } }
    var count: Int { bodies.count }
    func text(_ key: String, _ index: Int) -> String { "\(bodies[index][key] ?? "")" }
}
private struct PlannerServer: Transport {
    let asked = Asked(), fails: Bool
    var findsNew = false
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        await asked.note(request.httpBody)
        if fails { throw ServerError.offline }
        if request.url?.path().hasSuffix("new-recipes") == true {
            guard findsNew else { throw ServerError.offline }
            return (Data(#"{"recipes":[{"slot":"Lunch","from":"example.com","source":"site","why":"Quick.","recipe":{"id":"thai","title":"Thai soup","servings":2,"sourceUrl":"https://example.com/thai"}}]}"#.utf8), 200)
        }
        return (Data(#"{"dinners":[{"date":"2027-01-11","slot":"Lunch","kind":"cook","recipeId":"soup","title":"Soup","image":"","calories":500,"protein":null,"estimated":false,"cookedBefore":true,"missing":0,"why":"","cookServings":4,"eatServings":2,"swaps":[]}],"planned":[],"note":""}"#.utf8), 200)
    }
}
private struct Vault: SessionVault {
    func load() -> Session? { Session(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, userID: "user", email: "qa@example.test") }
    func save(_ session: Session?) {}
}

@MainActor struct MealPlannerTests {
    private func day(_ text: String) -> Day { try! JSONDecoder().decode(Day.self, from: Data("\"\(text)\"".utf8)) }
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private func planner(_ transport: PlannerServer) -> MealPlanner {
        let backend = Backend(url: URL(string: "http://test.invalid")!, key: "k")
        let planner = MealPlanner(server: CookbookServer(backend: backend, transport: transport, keeper: SessionKeeper(backend: backend, transport: transport, vault: Vault())), folder: folder)
        planner.open("user")
        return planner
    }
    private func library(_ ids: String..., plan: [PlannedMeal] = []) throws -> RecipeLibrary { RecipeLibrary(recipes: try JSONDecoder().decode([Recipe].self, from: Data("[\(ids.map { #"{"id":"\#($0)","title":"\#($0)"}"# }.joined(separator: ","))]".utf8)), plan: plan) }

    // Monday is January 11, 2027.
    @Test func weeksComeTwoDaysEarly() {
        let friday = PlanPeriod.current(today: day("2027-01-08"), firstWeekday: 2, finished: day("2027-01-04"))
        #expect(friday.week == day("2027-01-04"))
        let saturday = PlanPeriod.current(today: day("2027-01-09"), firstWeekday: 2, finished: day("2027-01-04"))
        #expect(saturday == PlanPeriod(week: day("2027-01-11"), from: day("2027-01-11"), through: day("2027-01-17")) && saturday.days == 7)
        let new = PlanPeriod.current(today: day("2027-01-09"), firstWeekday: 2, finished: nil)
        #expect(new.from == day("2027-01-09") && new.days == 9)
        let back = PlanPeriod.current(today: day("2027-01-13"), firstWeekday: 2, finished: day("2026-12-21"))
        #expect(back.from == day("2027-01-13") && back.through == day("2027-01-17"))
    }
    @Test func aSetIsMadeOnceAWeekAndKept() async throws {
        let server = PlannerServer(fails: false), planner = planner(server), saturday = day("2027-01-09")
        await planner.prepareIfNeeded(goals: Goals(), today: saturday)
        #expect(await server.asked.count == 0, "not before the questions are answered")
        var choices = PlanChoices()
        (choices.slots, choices.avoid, choices.newRecipes) = (["Lunch"], ["dairy"], 0)
        planner.save(choices)
        var goals = Goals()
        goals[.calories] = 2000
        for _ in 0..<2 { await planner.prepareIfNeeded(goals: goals, today: saturday) }
        #expect(await server.asked.count == 1)
        #expect(await server.asked.text("avoid", 0).contains("dairy"))
        let library = try library("soup")
        #expect(planner.proposal(in: library, today: saturday)?.dinners.first?.slot == "Lunch")
        let again = self.planner(server)
        #expect(again.saved == planner.saved && again.saved.proposal != nil, "it survives closing the app")
        let id = again.saved.proposal?.saveID
        again.edit { $0.swap("2027-01-11Lunch", to: $0.dinners[0].choice, recipeServings: 2) }
        #expect(again.saved.proposal?.saveID != id)
        again.finish()
        await again.prepareIfNeeded(goals: goals, today: saturday)
        #expect(await server.asked.count == 1 && again.saved.proposal == nil, "a week that was used or turned down isn't made again")
        await again.prepareIfNeeded(goals: goals, today: day("2027-01-16"))
        #expect(await server.asked.count == 2)
        again.remove("user")
        #expect(self.planner(server).saved == SavedPlanner())
    }
    @Test func whatNoLongerFitsIsLeftOut() async throws {
        let planner = planner(PlannerServer(fails: false)), today = day("2027-01-09")
        planner.save(PlanChoices())
        await planner.prepareIfNeeded(goals: Goals(), today: today)
        #expect(planner.proposal(in: try library("soup"), today: today) != nil)
        #expect(planner.proposal(in: try library("stew"), today: today) == nil, "the recipe was deleted")
        #expect(planner.proposal(in: try library("soup"), today: day("2027-01-12")) == nil, "the day has passed")
        let taken = PlannedMeal(id: "p", date: "2027-01-11", slot: "Lunch", kind: "cook", recipeId: "soup", batchId: "", cookServings: 2, eatServings: 2, done: false, note: "")
        #expect(planner.proposal(in: try library("soup", plan: [taken]), today: today) == nil, "someone planned it meanwhile")
        planner.save(PlanChoices(slots: ["Breakfast"]))
        #expect(planner.saved.proposal == nil, "other wishes need another set")
    }
    @Test func troubleIsSaidAndTriedAgain() async {
        let planner = planner(PlannerServer(fails: true))
        planner.save(PlanChoices())
        await planner.prepareIfNeeded(goals: Goals(), today: day("2027-01-09"))
        #expect(planner.problem == ServerError.offline.message && !planner.isPreparing && planner.saved.proposal == nil)
    }
    private func new(_ id: String, _ slot: String = "Lunch", servings: Double = 2) throws -> NewRecipe {
        try JSONDecoder().decode(NewRecipe.self, from: Data(#"{"slot":"\#(slot)","from":"example.com","source":"site","why":"Quick.","recipe":{"id":"\#(id)","title":"\#(id)","servings":\#(servings),"sourceUrl":"https://example.com/\#(id)"}}"#.utf8))
    }
    private func week(_ days: [String], planned: String = "[]") throws -> WeekSuggestion {
        try JSONDecoder().decode(WeekSuggestion.self, from: Data(#"{"note":"","planned":\#(planned),"dinners":[\#(days.enumerated().map { #"{"date":"\#($1)","slot":"Lunch","kind":"cook","recipeId":"r\#($0)","title":"","image":"","calories":null,"protein":null,"estimated":false,"cookedBefore":true,"missing":0,"why":"","cookServings":2,"eatServings":2,"swaps":[]}"# }.joined(separator: ","))]}"#.utf8))
    }
    @Test func newRecipesFillOpenDaysThenSpreadOut() throws {
        let period = PlanPeriod(week: day("2027-01-11"), from: day("2027-01-11"), through: day("2027-01-16"))
        let start = try week(["2027-01-11", "2027-01-12", "2027-01-13", "2027-01-14"], planned: #"[{"date":"2027-01-15","slot":"Lunch"}]"#)
        var set = start
        set.add([try new("a"), try new("b"), try new("c"), try new("d", "Dinner")], over: start, slots: ["Lunch"], servings: 2, period: period)
        #expect(set.dinners.map(\.choice.recipeId) == ["r0", "b", "r2", "c", "a"], "the open Saturday first, never the planned Friday")
        #expect(set.found?.count == 3 && set.newRecipe("a")?.from == "example.com" && set.dinners[4].date == day("2027-01-16"))
        let library = try library("r0", "r2")
        set.tidy(library, today: day("2027-01-11"))
        #expect(set.dinners.count == 5, "a new recipe stays though it isn't saved")
        #expect(try JSONDecoder().decode(WeekSuggestion.self, from: JSONEncoder().encode(set)) == set)
    }
    @Test func whatThePersonChangedStays() throws {
        let start = try week(["2027-01-11", "2027-01-12"]), period = PlanPeriod(week: day("2027-01-11"), from: day("2027-01-11"), through: day("2027-01-12"))
        var set = start
        set.swap("2027-01-11Lunch", to: DinnerChoice(try new("mine").recipe), recipeServings: 2)
        set.skip("2027-01-12Lunch")
        set.add([try new("a"), try new("b")], over: start, slots: ["Lunch"], servings: 2, period: period)
        #expect(set.dinners.map(\.choice.recipeId) == ["mine"])
    }
    @Test func answersFromBeforeAreKept() throws {
        let old = #"{"choices":{"slots":["Lunch"],"servings":3,"avoid":["dairy"],"firstWeekday":1,"makesWeeks":false},"finished":"2027-01-04"}"#
        let saved = try JSONDecoder().decode(SavedPlanner.self, from: Data(old.utf8))
        #expect(saved.choices == PlanChoices(slots: ["Lunch"], servings: 3, avoid: ["dairy"], firstWeekday: 1, makesWeeks: false))
    }
    @Test func newRecipesJoinOnceAndTroubleWaitsForThePerson() async throws {
        let server = PlannerServer(fails: false, findsNew: true), planner = planner(server), saturday = day("2027-01-09")
        planner.save(PlanChoices(slots: ["Lunch"], tastes: "Thai", newRecipes: 1))
        for _ in 0..<2 { await planner.prepareIfNeeded(goals: Goals(), today: saturday) }
        #expect(await server.asked.count == 2, "one set and one search, however often the app opens")
        #expect(await server.asked.text("tastes", 1) == "Thai")
        #expect(planner.saved.proposal?.week.found?.map(\.recipe.id) == ["thai"] && planner.saved.shown == [ShownRecipe(url: "https://example.com/thai", title: "Thai soup")])
        let failing = PlannerServer(fails: false), other = self.planner(failing)
        other.remove("user"); other.open("user")
        other.save(PlanChoices(slots: ["Lunch"]))
        for _ in 0..<2 { await other.prepareIfNeeded(goals: Goals(), today: saturday) }
        #expect(await failing.asked.count == 2 && other.findingProblem != nil && !other.isFinding && other.saved.proposal != nil)
    }
    @Test func theReminderComesTwoDaysBefore() {
        #expect(WeekReminder.time(firstWeekday: 2).weekday == 7 && WeekReminder.time(firstWeekday: 1).weekday == 6 && WeekReminder.time(firstWeekday: 3).weekday == 1)
    }
}

struct RecipeDraftTests {
    private func line(_ name: String, _ raw: String) -> Recipe.Ingredient { Recipe.Ingredient(id: name, name: name, amount: 1, unit: "cup", group: "Sauce", note: "", raw: raw) }

    @Test func untouchedIngredientsKeepTheirDetails() {
        var draft = RecipeDraft.blank()
        #expect(!draft.canSave)
        var recipe = draft.recipe
        (recipe.title, recipe.ingredients, recipe.steps) = ("Soup", [line("rice", "1 cup rice"), line("salt", "")], ["Boil\nand stir.", "Serve."])
        draft = RecipeDraft(recipe)
        #expect(draft.canSave && draft.ingredients == "1 cup rice\n1 cup salt" && draft.steps == "Boil and stir.\nServe.")
        #expect(draft.newLines.isEmpty && draft.finished(parsed: []).ingredients == recipe.ingredients)
        draft.ingredients = "2 eggs\n1 cup rice\n\n"
        #expect(draft.newLines == ["2 eggs"])
        #expect(draft.finished(parsed: [line("eggs", "2 eggs")]).ingredients.map(\.name) == ["eggs", "rice"])
        #expect(draft.finished(parsed: []).nutrition == nil)
        draft.calories = 500
        #expect(draft.finished(parsed: []).nutrition?.calories == 500)
    }
    @Test func whatClaudeReadsNeverReplacesWhatWasWritten() {
        var draft = RecipeDraft.blank(category: "Breakfast")
        (draft.title, draft.steps) = ("My bowls", "Mix.")
        draft.fill(ReadRecipe(title: "Bowls", servings: 4, prepMinutes: 5, cookMinutes: 0, ingredients: [line("rice", "1 cup rice")], steps: ["Cook."], missing: ["No heat given"]))
        #expect(draft.title == "My bowls" && draft.steps == "Mix." && draft.ingredients == "1 cup rice" && draft.servings == 4)
        #expect(draft.warnings == ["No heat given"] && draft.newLines.isEmpty && draft.finished(parsed: []).categories == ["Breakfast"])
    }
    @Test func ideasComeFromClaudeOrTheShelf() throws {
        let ideas = try JSONDecoder().decode([RecipeIdea].self, from: Data(#"[{"url":"https://www.youtube.com/watch?v=a","title":"Bowls","source":"youtube","from":"YouTube","why":"Quick.","calories":null,"protein":null,"minutes":30},{"id":"x","url":"https://www.example.com/a","title":"Pie","source":"site","image":"","author":"","reason":"New","createdAt":""}]"#.utf8))
        #expect(ideas[0].isVideo && ideas[0].minutes == 30 && ideas[1].from == "example.com" && ideas[1].why == "New" && !ideas[1].isVideo)
    }
}

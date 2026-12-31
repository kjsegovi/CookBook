import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import CookBook

private struct PretendReader: MealReader {
    var meal = SeenMeal(foods: []), obstacle: String? = nil
    func read(_ picture: CGImage) async throws -> SeenMeal { meal }
}
private func food(_ name: String, _ calories: Double) -> Food {
    Food(id: name, name: name, brand: "", source: "usda", basis: .g, per100: Amounts([.calories: calories, .protein: 10]), portions: [.init(label: "1 cup", quantity: 200)])
}

@MainActor struct MealPhotoTests {
    private var picture: Data { UIGraphicsImageRenderer(size: CGSize(width: 1500, height: 500)).jpegData(withCompressionQuality: 0.8) { $0.fill(CGRect(x: 0, y: 0, width: 1500, height: 500)) } }
    private func photo(_ meal: SeenMeal, _ find: @escaping @Sendable (String) async throws -> [Food]) async -> PhotoMeal {
        let photo = PhotoMeal(reader: PretendReader(meal: meal), find: find)
        photo.open(picture)
        await photo.wait()
        return photo
    }

    @Test func foodsAreLookedUpAndWaitForTheirCheck() async throws {
        let meal = SeenMeal(foods: [SeenFood(name: "rice, white, cooked", grams: 150), SeenFood(name: "mystery stew", grams: 200)], looksCookedInFat: true)
        let photo = await photo(meal) { name in
            switch name { case "Rice": [food("Rice, raw", 365), food("Rice, cooked", 130)]; case "Olive oil": [food("Oil, olive", 900)]; default: [] }
        }
        #expect(photo.phase == .checking && !photo.isLooking && photo.unknownCount == 1)
        #expect(photo.items.map(\.isGuess) == [false, false, true])
        #expect(photo.total[.calories]?.rounded() == 240)
        let entries = photo.entries(.dinner)
        #expect(entries.count == 2 && entries.allSatisfy { $0.estimated == true && $0.meal == .dinner })
        #expect(entries[0].portionText == "150 g" && entries[0].foodID == "Rice, cooked")
        photo.change(photo.items[0].id) { ($0.portion, $0.count) = (.init(label: "1 cup", quantity: 200), 2) }
        #expect(photo.items[0].amountText == "2 × cup" && photo.entries(.dinner)[0].amounts[.calories] == 520)
    }
    @Test func cookedFoodIsNeverCountedAsRaw() {
        let raw = food("Rice, white, raw", 365), cooked = food("Rice, white, cooked", 130), apple = food("Apples, raw", 52)
        #expect(PhotoMeal.match("Rice, cooked", [raw, cooked]) == cooked)
        #expect(PhotoMeal.match("Rice, cooked", [raw]) == nil, "the person chooses instead")
        #expect(PhotoMeal.match("Apple", [apple]) == apple)
    }
    @Test func anEmptyPlateOrABadFileSaysSo() async {
        let empty = await photo(SeenMeal(foods: [])) { _ in [] }
        #expect(empty.phase == .choosing && empty.problem?.contains("No food") == true)
        empty.open(Data("not a picture".utf8))
        #expect(empty.phase == .choosing && empty.picture == nil && empty.problem != nil)
    }
    @Test func aFailedLookupKeepsTheFood() async {
        let photo = await photo(SeenMeal(foods: [SeenFood(name: "Egg", grams: 50)])) { _ in throw ServerError.offline }
        #expect(photo.items.map(\.name) == ["Egg"] && photo.unknownCount == 1 && photo.problem == ServerError.offline.message)
        #expect(photo.entries(.lunch).isEmpty)
    }
    @Test func repeatsAndWildWeightsAreTidied() {
        let tidy = PhotoMeal.tidy([SeenFood(name: " egg ", grams: 50), SeenFood(name: "Egg", grams: 60), SeenFood(name: "", grams: 5), SeenFood(name: "Bread", grams: 90_000)])
        #expect(tidy == [SeenFood(name: "Egg", grams: 110), SeenFood(name: "Bread", grams: 1500)])
    }
    @Test func onlyASmallCopyIsRead() throws {
        let small = try #require(PhotoMeal.small(picture))
        #expect(max(small.width, small.height) == 1024)
    }
}

struct WeekPlanTests {
    private func week() throws -> WeekSuggestion {
        func dinner(_ date: String, _ id: String, _ more: String) -> String {
            #"{"date":"\#(date)","recipeId":"\#(id)","title":"\#(id)","image":"","calories":500,"protein":null,"estimated":true,"cookedBefore":true,"missing":0,"why":"A favorite.","#
                + more + #","swaps":[{"recipeId":"soup","title":"Soup","image":"","calories":null,"protein":null,"estimated":false,"cookedBefore":false,"missing":1,"why":""},{"recipeId":"stew","title":"Stew","image":"","calories":null,"protein":null,"estimated":false,"cookedBefore":false,"missing":1,"why":""}]}"#
        }
        return try JSONDecoder().decode(WeekSuggestion.self, from: Data((#"{"dinners":["# + [
            dinner("2027-01-04", "stew", #""kind":"cook","cookServings":4,"eatServings":2"#),
            dinner("2027-01-05", "chili", #""kind":"leftover","batchId":"b1","cookServings":0,"eatServings":2"#),
            dinner("2027-01-06", "stew", #""kind":"leftover","leftoverOf":"2027-01-04","cookServings":0,"eatServings":2"#),
        ].joined(separator: ",") + #"],"planned":[],"note":""}"#).utf8))
    }

    @Test func aSwapTakesItsLeftoversAlong() throws {
        var week = try week()
        let soup = try #require(week.swaps(for: week.dinners[0]).first)
        #expect(week.swaps(for: week.dinners[0]).map(\.recipeId) == ["soup"], "what's already in the week isn't offered")
        week.swap(week.dinners[0].id, to: soup, recipeServings: 6)
        #expect(week.dinners.map(\.choice.recipeId) == ["soup", "chili", "soup"] && week.dinners[0].cookServings == 6)
        #expect(week.swaps(for: week.dinners[0]).map(\.recipeId) == ["stew"], "the first pick can come back")
    }
    @Test func aSmallRecipeLeavesNoLeftovers() throws {
        var week = try week()
        week.swap(week.dinners[0].id, to: week.dinners[0].swaps[0], recipeServings: 2)
        #expect(week.dinners.map(\.choice.recipeId) == ["soup", "chili"])
    }
    @Test func swappingLeftoversCooksInstead() throws {
        var week = try week()
        week.swap(week.dinners[1].id, to: week.dinners[1].swaps[0], recipeServings: 1)
        let meal = week.meals[1]
        #expect(meal.kind == "cook" && meal.batchId == nil && meal.cookServings == 2 && meal.eatServings == 2)
    }
    @Test func skippingADayDropsItsLeftovers() throws {
        var week = try week()
        week.skip(week.dinners[0].id)
        #expect(week.dinners.map(\.choice.recipeId) == ["chili"])
    }
    @Test func dinnerCountsTowardWhatIsLeft() {
        var goals = Goals()
        goals[.calories] = 1900
        #expect(goals.calorieLeftText(after: 900, planned: nil) == "About 1,000 left")
        #expect(goals.calorieLeftText(after: 900, planned: 540) == "About 460 left, with dinner planned")
        goals.caloriesAtMost = 2100
        #expect(goals.calorieLeftText(after: 1500, planned: 500) == "The planned dinner brings you into your range")
        #expect(goals.calorieLeftText(after: 1500, planned: 900) == "About 400 to 600 left. The planned dinner is a little more")
    }
    @Test func boughtFoodGoesWhereItKeeps() {
        #expect(GroceriesScreen.place(for: "Dairy & eggs") == "Fridge" && GroceriesScreen.place(for: "Frozen") == "Freezer" && GroceriesScreen.place(for: "Grains") == "Pantry")
    }
}

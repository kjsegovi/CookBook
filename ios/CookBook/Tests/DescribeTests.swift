import Foundation
import Testing
@testable import CookBook

@MainActor struct DescribeTests {
    private static let answer = #"{"foods":[{"name":"Pesto pizza","brand":"Trader Joe’s","portion":"1/3 pizza (140 g)","count":2,"amounts":{"calories":330,"protein":13},"source":{"title":"Pesto pizza","url":"https://example.com/pizza"}},{"name":"Side salad","brand":"","portion":"1 bowl","count":1,"amounts":{"calories":120},"source":null}]}"#
    private struct Answer: Decodable { let foods: [DescribedFood] }

    @Test func foodsWaitForTheirCheckAndKeepTheirPortion() async throws {
        let foods = try JSONDecoder().decode(Answer.self, from: Data(Self.answer.utf8)).foods
        let described = DescribedMeal(" pizza and salad ") { words in #expect(words == "pizza and salad"); return foods }
        described.start()
        #expect(described.phase == .asking && !described.canAsk)
        await described.wait()
        #expect(described.phase == .checking && described.total[.calories] == 780)
        let entries = described.entries(.dinner)
        #expect(entries.map(\.estimated) == [nil, true], "numbers from a page aren't called an estimate")
        #expect(entries[0].amounts[.protein] == 26 && entries[0].brand == "Trader Joe’s" && entries[1].brand == nil)
        #expect(entries[0].with(count: 1).amounts[.calories] == 330)
        described.items[0].food.count = 1
        #expect(described.total[.calories] == 450)
        described.rewrite()
        #expect(described.phase == .writing && described.items.isEmpty && described.words == "pizza and salad")
    }
    @Test func problemsLeaveTheWordsToChange() async {
        let nothing = DescribedMeal("my shoes") { _ in [] }
        nothing.start(); await nothing.wait()
        #expect(nothing.phase == .writing && nothing.problem != nil && nothing.text == "my shoes")
        let offline = DescribedMeal("pizza") { _ in throw ServerError.offline }
        offline.start(); await offline.wait()
        #expect(offline.problem == ServerError.offline.message)
        #expect(!DescribedMeal(" a ") { _ in [] }.canAsk)
    }
}

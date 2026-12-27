import Foundation
import Observation

/// One food Claude worked out from a description. Amounts are for one portion.
struct DescribedFood: Decodable, Equatable, Sendable {
    struct Source: Decodable, Equatable, Sendable { var title: String, url: URL }
    var name: String, brand: String, portion: String, count: Double
    var amounts: Amounts
    /// The page the numbers came from. Without one, they are an estimate.
    var source: Source?

    func logged(_ meal: Meal, at date: Date = .now) -> LoggedFood {
        LoggedFood(name: name, brand: brand.isEmpty ? nil : brand, meal: meal, amounts: amounts.scaled(by: count), portion: portion, count: count, loggedAt: date, estimated: source == nil ? true : nil)
    }
}

/// Food someone describes, worked out by Claude and then checked by the person. Kept only while its screen is open.
@MainActor @Observable
final class DescribedMeal {
    struct Item: Identifiable, Equatable { let id = UUID(); var food: DescribedFood }
    enum Phase: Equatable { case writing, asking, checking }

    var text: String
    private(set) var phase = Phase.writing
    private(set) var problem: String?
    var items: [Item] = []

    @ObservationIgnored private let ask: @Sendable (String) async throws -> [DescribedFood]
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ text: String = "", ask: @escaping @Sendable (String) async throws -> [DescribedFood]) { (self.text, self.ask) = (text, ask) }

    var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canAsk: Bool { words.count >= 3 && phase != .asking }
    var total: Amounts { items.reduce(into: Amounts()) { $0.add($1.food.amounts.scaled(by: $1.food.count)) } }

    func start() {
        guard canAsk else { return }
        let words = String(words.prefix(500))
        (phase, problem, items) = (.asking, nil, [])
        work = Task {
            let answer: Result<[DescribedFood], any Error>
            do { answer = .success(try await ask(words)) } catch { answer = .failure(error) }
            guard !Task.isCancelled else { return }
            switch answer {
            case .success(let foods) where foods.isEmpty: (phase, problem) = (.writing, "Claude found no food in that. Say what you had, and about how much.")
            case .success(let foods): (phase, items) = (.checking, foods.map { Item(food: $0) })
            case .failure(let error): (phase, problem) = (.writing, (error as? ServerError)?.message ?? ServerError.offline.message)
            }
        }
    }
    /// Back to the words, to change them.
    func rewrite() {
        work?.cancel()
        (phase, problem, items) = (.writing, nil, [])
    }
    func wait() async { await work?.value }
    func entries(_ meal: Meal, at date: Date = .now) -> [LoggedFood] { items.map { $0.food.logged(meal, at: date) } }
}

import FoundationModels
import ImageIO
import Observation
import UIKit

/// One food seen in a picture, with a guess at its weight.
struct SeenFood: Equatable, Sendable { var name: String, grams: Double }
struct SeenMeal: Equatable, Sendable { var foods: [SeenFood], looksCookedInFat = false }

/// Says what is on the plate. Replaced by a made-up one in tests.
protocol MealReader: Sendable {
    /// Why pictures can't be read here, in words for the person, or nil when they can.
    @MainActor var obstacle: String? { get }
    @MainActor func read(_ picture: CGImage) async throws -> SeenMeal
}

/// Apple's own model on this iPhone. The picture never leaves the phone.
struct OnDeviceReader: MealReader {
    @Generable struct Plate {
        @Generable struct Item {
            @Guide(description: "Plain name with how it was prepared, such as: rice, white, cooked")
            let food: String
            @Guide(description: "Weight of the visible portion", .range(1...1500))
            let grams: Int
        }
        @Guide(description: "Each different food or drink once, biggest first", .maximumCount(8))
        let foods: [Item]
        @Guide(description: "Fried, roasted in oil, or visibly shiny with oil or butter")
        let cookedInFat: Bool
    }

    var obstacle: String? {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available: return model.capabilities.contains(.vision) ? nil : "This iPhone can’t read pictures by itself."
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in Settings to read pictures on this iPhone."
        case .unavailable(.modelNotReady): return "Your iPhone is still getting ready to read pictures. Try again later."
        default: return "This iPhone can’t read pictures by itself."
        }
    }
    func read(_ picture: CGImage) async throws -> SeenMeal {
        let session = LanguageModelSession {
            """
            You are a careful food diary assistant who looks at a picture of a meal. \
            List only foods you can see. Never list plates, cutlery or people. \
            If the picture shows no food, return an empty list.
            """
        }
        let plate = try await session.respond(generating: Plate.self) {
            "Which foods are in this picture, and about how many grams of each? Use the plate, bowl or cutlery to judge the size."
            Attachment(picture)
        }.content
        return SeenMeal(foods: plate.foods.map { SeenFood(name: $0.food, grams: Double($0.grams)) }, looksCookedInFat: plate.cookedInFat)
    }
}

/// A meal worked out from one picture, for the person to check. Kept only while its screen is open.
@MainActor @Observable
final class PhotoMeal {
    struct Item: Identifiable, Equatable {
        enum Match: Equatable { case looking, found(Food), unknown }
        let id = UUID()
        var name: String, match: Match, portion: Food.Portion, count: Double
        /// A guess at something the picture can't show.
        var isGuess = false

        var food: Food? { if case .found(let food) = match { food } else { nil } }
        var quantity: Double { portion.quantity * count }
        var amounts: Amounts? { food?.amounts(quantity) }
        var amountText: String {
            let number = count.formatted(.number.precision(.fractionLength(0...2))), label = portion.label.hasPrefix("1 ") ? String(portion.label.dropFirst(2)) : portion.label
            // Two of "1 cup" read "2 × cup", as in the log; plain weights read "150 g".
            return portion.quantity == 1 ? "\(number) \(label)" : count == 1 ? portion.label : "\(number) × \(label)"
        }
        func logged(_ meal: Meal, at date: Date) -> LoggedFood? {
            guard let food, count > 0 else { return nil }
            var logged = food.logged(portion, count: count, meal: meal, at: date)
            if portion.quantity == 1 { (logged.portion, logged.count) = (amountText, 1) }
            logged.estimated = true
            return logged
        }
    }
    enum Phase: Equatable { case choosing, reading, checking }

    private(set) var phase = Phase.choosing
    private(set) var picture: UIImage?
    private(set) var problem: String?
    var items: [Item] = []

    @ObservationIgnored let reader: any MealReader
    @ObservationIgnored private let find: @Sendable (String) async throws -> [Food]
    @ObservationIgnored private var work: Task<Void, Never>?

    init(reader: any MealReader = OnDeviceReader(), find: @escaping @Sendable (String) async throws -> [Food]) { (self.reader, self.find) = (reader, find) }

    var total: Amounts { items.compactMap(\.amounts).reduce(into: Amounts()) { $0.add($1) } }
    var isLooking: Bool { items.contains { $0.match == .looking } }
    var unknownCount: Int { items.count { $0.match == .unknown } }

    func startOver() {
        work?.cancel()
        (phase, picture, problem, items) = (.choosing, nil, nil, [])
    }
    /// Reads a picture. `data` may be any photo; only a small copy is looked at.
    func open(_ data: Data?) {
        startOver()
        guard let data, let small = Self.small(data) else { problem = "That picture couldn’t be opened."; return }
        picture = UIImage(cgImage: small)
        phase = .reading
        work = Task { await read(small) }
    }
    func wait() async { await work?.value }

    private func read(_ small: CGImage) async {
        let answer: Result<SeenMeal, any Error>
        do { answer = .success(try await reader.read(small)) } catch { answer = .failure(error) }
        guard !Task.isCancelled else { return }
        switch answer {
        case .failure(let error):
            (phase, problem) = (.choosing, Self.message(error))
        case .success(let meal):
            let seen = Self.tidy(meal.foods)
            guard !seen.isEmpty else { (phase, problem) = (.choosing, "No food was found in that picture. Try one from above, in good light."); return }
            items = seen.map { Item(name: $0.name, match: .looking, portion: .init(label: "1 g", quantity: 1), count: $0.grams) }
            if meal.looksCookedInFat { items.append(Item(name: "Olive oil", match: .looking, portion: .init(label: "1 g", quantity: 1), count: 5, isGuess: true)) }
            phase = .checking
            await withTaskGroup { group in
                for item in items { group.addTask { await self.look(up: item.id) } }
            }
        }
    }
    /// The same food named twice becomes one, and weights stay believable.
    static func tidy(_ foods: [SeenFood]) -> [SeenFood] {
        var kept: [SeenFood] = []
        for food in foods {
            let name = String(food.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)), grams = min(max(food.grams, 1), 1500)
            guard !name.isEmpty else { continue }
            if let index = kept.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { kept[index].grams = min(kept[index].grams + grams, 1500) }
            else { kept.append(SeenFood(name: name.prefix(1).uppercased() + name.dropFirst(), grams: grams)) }
        }
        return Array(kept.prefix(8))
    }
    /// The best listing for a food on a plate. Dry rice holds three times the calories of cooked rice, so cooked food is never counted as raw.
    static func match(_ name: String, _ foods: [Food]) -> Food? {
        func has(_ text: String, _ words: [String]) -> Bool {
            let parts = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
            return words.contains { parts.contains($0) }
        }
        let cooked = ["cooked", "boiled", "fried", "grilled", "roasted", "baked", "steamed", "scrambled", "poached", "sauteed", "braised", "stewed", "toasted"]
        guard has(name, cooked) else { return foods.first }
        let ready = foods.filter { !has($0.name, ["raw", "dry", "uncooked", "unprepared"]) }
        return ready.first { has($0.name, cooked) } ?? ready.first
    }
    func look(up id: UUID) async {
        guard let item = items.first(where: { $0.id == id }) else { return }
        change(id) { $0.match = .looking }
        do {
            var match = Self.match(item.name, try await find(item.name))
            // A long name may match nothing, so the food's own name gets a try.
            let short = item.name.prefix { $0 != "," && $0 != "(" }.trimmingCharacters(in: .whitespaces)
            if match == nil, short.count >= 2, short != item.name { match = Self.match(item.name, try await find(short)) }
            guard !Task.isCancelled else { return }
            change(id) { $0.match = match.map(Item.Match.found) ?? .unknown }
        } catch {
            guard !Task.isCancelled else { return }
            change(id) { $0.match = .unknown }
            problem = (error as? ServerError)?.message ?? ServerError.offline.message
        }
    }
    func change(_ id: UUID, _ edit: (inout Item) -> Void) { if let index = items.firstIndex(where: { $0.id == id }) { edit(&items[index]) } }
    func add(_ food: Food) { items.append(Item(name: food.name, match: .found(food), portion: food.choices[0], count: 1)) }
    func entries(_ meal: Meal, at date: Date = .now) -> [LoggedFood] { items.compactMap { $0.logged(meal, at: date) } }

    private static func message(_ error: any Error) -> String {
        switch error as? LanguageModelError {
        case .guardrailViolation, .refusal: "Your iPhone couldn’t read that picture. Try another one."
        case .rateLimited: "Your iPhone is busy. Try again in a moment."
        case .unsupportedLanguageOrLocale: "Your iPhone can’t read pictures in this language yet."
        default: "That picture couldn’t be read. Please try again."
        }
    }
    /// A copy at most 1,024 points wide or tall, turned the right way up.
    static func small(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary)
    }
}

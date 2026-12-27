import Foundation

/// One recipe as the server stores it. Older records lack some fields, so every field has a fallback.
struct Recipe: Codable, Equatable, Identifiable, Sendable {
    struct Ingredient: Codable, Equatable, Identifiable, Sendable {
        var id: String, name: String, amount: Double?, unit: String, group: String, note: String, raw: String
    }
    struct Nutrition: Codable, Equatable, Sendable {
        var calories: Double?, protein: Double?, carbs: Double?, fat: Double?, fiber: Double?, sugar: Double?, sodium: Double?
        var servingSize: String?, text: String?, estimated: Bool?
    }

    var id: String, title: String, description: String
    var servings: Double, prepMinutes: Double, cookMinutes: Double
    var categories: [String], tags: [String]
    var favorite: Bool, wantToTry: Bool, rating: Int
    var images: [String], sourceUrl: String, author: String
    var ingredients: [Ingredient], steps: [String], notes: String
    var createdAt: String, related: [String], nutrition: Nutrition?

    var totalMinutes: Double { prepMinutes + cookMinutes }
    /// Only web links are opened; anything else in the field is ignored.
    var sourceLink: URL? { URL(string: sourceUrl).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil } }
}

extension Recipe {
    private enum Keys: String, CodingKey {
        case id, title, description, servings, prepMinutes, cookMinutes, category, categories, tags, favorite, wantToTry, rating
        case image, images, sourceUrl, author, ingredients, steps, notes, createdAt, related, nutrition
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func get<T: Decodable>(_ key: Keys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        id = try c.decode(String.self, forKey: .id)
        title = get(.title, ""); description = get(.description, "")
        servings = max(get(.servings, 1.0), 0.000001)
        prepMinutes = get(.prepMinutes, 0); cookMinutes = get(.cookMinutes, 0)
        let category = get(.category, ""), image = get(.image, "")
        let categoryList: [String] = get(.categories, []), imageList: [String] = get(.images, [])
        categories = categoryList.isEmpty ? [category].filter { !$0.isEmpty } : categoryList
        images = imageList.isEmpty ? [image].filter { !$0.isEmpty } : imageList
        tags = get(.tags, []); favorite = get(.favorite, false); wantToTry = get(.wantToTry, false)
        rating = Int(get(.rating, 0.0))
        sourceUrl = get(.sourceUrl, ""); author = get(.author, "")
        ingredients = get(.ingredients, []); steps = get(.steps, []); notes = get(.notes, "")
        createdAt = get(.createdAt, ""); related = get(.related, [])
        nutrition = get(.nutrition, nil as Nutrition?)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id); try c.encode(title, forKey: .title); try c.encode(description, forKey: .description)
        try c.encode(servings, forKey: .servings); try c.encode(prepMinutes, forKey: .prepMinutes); try c.encode(cookMinutes, forKey: .cookMinutes)
        try c.encode(categories, forKey: .categories); try c.encode(tags, forKey: .tags)
        try c.encode(favorite, forKey: .favorite); try c.encode(wantToTry, forKey: .wantToTry); try c.encode(rating, forKey: .rating)
        try c.encode(images, forKey: .images); try c.encode(sourceUrl, forKey: .sourceUrl); try c.encode(author, forKey: .author)
        try c.encode(ingredients, forKey: .ingredients); try c.encode(steps, forKey: .steps); try c.encode(notes, forKey: .notes)
        try c.encode(createdAt, forKey: .createdAt); try c.encode(related, forKey: .related); try c.encodeIfPresent(nutrition, forKey: .nutrition)
    }
}

extension Recipe.Ingredient {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
        id = try c.decode(String.self, forKey: .id)
        amount = try? c.decodeIfPresent(Double.self, forKey: .amount)
        name = text(.name); unit = text(.unit); group = text(.group); note = text(.note); raw = text(.raw)
    }

    /// The amount for a different number of servings, rounded and written as on the website.
    func amountText(servings: Double, original: Double) -> String? {
        guard let amount else { return nil }
        let rounded = (amount * servings / original * 100).rounded() / 100
        let number = rounded.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        return unit.isEmpty ? number : number + " " + unit
    }
}

/// A finished cook, shown as the recipe's cooking history.
struct CookedBatch: Codable, Equatable, Identifiable, Sendable {
    var id: String, recipeId: String, cookedServings: Double, remaining: Double, preparedAt: String
}

import Foundation

/// The copy of the cookbook kept on this phone, at a known server revision.
struct SavedCookbook: Codable, Equatable, Sendable {
    /// Raise when this app starts keeping more collections, so the next read fetches everything.
    static let currentFormat = 1
    var format = currentFormat
    var householdId: String
    var revision: Int
    var recipes: [Recipe]
    var batches: [CookedBatch]
}

/// What the server answers to "what changed since revision N?".
enum CookbookReply: Decodable, Sendable {
    struct Change<Row: Decodable & Sendable>: Decodable, Sendable { var upsert: [Row], remove: [String], order: [String]? }
    struct State: Decodable, Sendable { var recipes: [Recipe], batches: [CookedBatch] }
    struct Collections: Decodable, Sendable { var recipes: Change<Recipe>?, batches: Change<CookedBatch>? }
    struct Patch: Decodable, Sendable { var collections: Collections }

    case unchanged
    case full(SavedCookbook)
    case delta(base: Int, revision: Int, household: String, Patch)

    private enum Keys: CodingKey { case householdId, revision, baseRevision, unchanged, state, patch }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let household = try c.decode(String.self, forKey: .householdId), revision = try c.decode(Int.self, forKey: .revision)
        if try c.decodeIfPresent(Bool.self, forKey: .unchanged) == true { self = .unchanged }
        else if let state = try c.decodeIfPresent(State.self, forKey: .state) {
            self = .full(SavedCookbook(householdId: household, revision: revision, recipes: state.recipes, batches: state.batches))
        } else {
            self = .delta(base: try c.decode(Int.self, forKey: .baseRevision), revision: revision, household: household, try c.decode(Patch.self, forKey: .patch))
        }
    }
}

extension SavedCookbook {
    /// Applies a set of changes, or returns nil when they don't fit this copy and everything must be read again.
    func applying(base: Int, revision: Int, household: String, _ patch: CookbookReply.Patch) -> SavedCookbook? {
        guard base == self.revision, household == householdId,
              let recipes = Self.merge(recipes, patch.collections.recipes),
              let batches = Self.merge(batches, patch.collections.batches) else { return nil }
        return SavedCookbook(householdId: householdId, revision: revision, recipes: recipes, batches: batches)
    }
    private static func merge<Row: Identifiable & Decodable & Sendable>(_ rows: [Row], _ change: CookbookReply.Change<Row>?) -> [Row]? where Row.ID == String {
        guard let change else { return rows }
        var order = rows.map(\.id), byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for id in change.remove { byID[id] = nil }
        for row in change.upsert { if byID.updateValue(row, forKey: row.id) == nil { order.append(row.id) } }
        order = change.order ?? order.filter { byID[$0] != nil }
        let merged = order.compactMap { byID[$0] }
        return merged.count == byID.count && order.count == merged.count && Set(order).count == order.count ? merged : nil
    }
}

/// Keeps each account's copy in its own file. Signing out removes it.
struct CookbookFiles: Sendable {
    let folder: URL
    init(folder: URL = .applicationSupportDirectory.appending(path: "Cookbook", directoryHint: .isDirectory)) { self.folder = folder }

    private func file(_ userID: String) -> URL { folder.appending(path: "cookbook-\(userID.filter { $0.isLetter || $0.isNumber || $0 == "-" }).json") }
    func load(_ userID: String) -> SavedCookbook? {
        guard let data = try? Data(contentsOf: file(userID)), let saved = try? JSONDecoder().decode(SavedCookbook.self, from: data),
              saved.format == SavedCookbook.currentFormat else { return nil }
        return saved
    }
    func save(_ cookbook: SavedCookbook, _ userID: String) throws {
        try Self.prepare(folder)
        try JSONEncoder().encode(cookbook).write(to: file(userID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    func remove(_ userID: String) { try? FileManager.default.removeItem(at: file(userID)) }

    /// Everything here can be downloaded again, so it stays out of iCloud backups.
    static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }
}

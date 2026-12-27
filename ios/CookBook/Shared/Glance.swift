import Foundation

/// The day in short, for the widgets and the watch. The app writes it; they only read it.
struct Glance: Codable, Equatable, Sendable {
    /// A water drink that is already in the numbers here.
    struct Drink: Codable, Equatable, Sendable { var id: UUID, milliliters: Double }

    var account: String, writtenAt = Date.now
    var day: Day, amounts = Amounts(), goals = Goals(), water = 0.0, drinks: [Drink] = []
    var steps: Double?, readsSteps = false, exerciseMinutes = 0.0
    /// What is planned for dinner and not eaten yet.
    var dinner: String?

    /// The same person on another day. Yesterday's numbers never show as today's.
    func on(_ new: Day) -> Glance {
        guard new != day else { return self }
        return Glance(account: account, writtenAt: writtenAt, day: new, goals: goals, steps: nil, readsSteps: readsSteps)
    }
    /// With the drinks added or taken back on a widget or the watch that the app hasn't seen yet.
    func with(_ waiting: [Waiting]) -> Glance {
        var glance = self
        let removed = Set(waiting.compactMap { if case .removed(let id) = $0.change { id } else { nil } })
        for drink in drinks where removed.contains(drink.id) { glance.water -= drink.milliliters }
        for case .added(let entry) in waiting.map(\.change) where entry.day == day && !removed.contains(entry.id) && !drinks.contains(where: { $0.id == entry.id }) {
            glance.amounts.add(entry.amounts)
            if let drink = entry.drink, drink.countsAsWater { glance.water += drink.milliliters }
        }
        return glance
    }
    var waterGoal: Double? { goals.waterMilliliters }
    var calories: Double { amounts[.calories] ?? 0 }
    var link: String { dinner == nil ? "add/dinner" : "tonight" }
}

/// Something done on a widget or the watch, on its way to the app.
struct Waiting: Codable, Equatable, Sendable {
    enum Change: Codable, Equatable, Sendable { case added(LogEntry), removed(UUID) }
    var account: String, at = Date.now, change: Change
    var name: String { switch change { case .added(let entry): "add-\(entry.id)"; case .removed(let id): "remove-\(id)" } }

    static func water(_ milliliters: Double, account: String, at date: Date = .now) -> Waiting {
        let drink = LoggedDrink(name: "Water", milliliters: milliliters, countsAsWater: true, amounts: Amounts(), loggedAt: date)
        return Waiting(account: account, at: date, change: .added(LogEntry(day: Day(date), changedAt: date, .drink(drink))))
    }
}

/// The folder the app shares with its widgets. The watch has one of its own.
struct GlanceBox: Sendable {
    let folder: URL
    init(folder: URL) { self.folder = folder }
    static let shared = GlanceBox(folder: {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String ?? ""
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) ?? .applicationSupportDirectory
        return base.appending(path: "Glance", directoryHint: .isDirectory)
    }())
    private var file: URL { folder.appending(path: "glance.json") }
    private var queue: URL { folder.appending(path: "Waiting", directoryHint: .isDirectory) }

    func load() -> Glance? { read(file) }
    func save(_ glance: Glance?) {
        guard let glance else { return remove(file) }
        write(glance, to: file)
    }
    /// The glance as it should show now, with anything still waiting.
    func current(_ day: Day = .today) -> Glance? { load().map { $0.on(day).with(waiting(for: $0.account)) } }

    func add(_ waiting: Waiting) { write(waiting, to: queue.appending(path: waiting.name + ".json")) }
    func waiting(for account: String) -> [Waiting] { all().filter { $0.account == account } }
    func remove(_ waiting: Waiting) { remove(queue.appending(path: waiting.name + ".json")) }

    /// Adds water for the person signed in. Returns nil when nobody is.
    @discardableResult func addWater(_ milliliters: Double, at date: Date = .now) -> Waiting? {
        guard let account = load()?.account else { return nil }
        let new = Waiting.water(milliliters, account: account, at: date)
        add(new)
        return new
    }
    /// On the watch: takes in the phone's newer glance and forgets what it already counts.
    func receive(_ glance: Glance) {
        if let known = load(), known.account == glance.account, known.writtenAt > glance.writtenAt { return }
        let counted = Set(glance.drinks.map(\.id)), waiting = waiting(for: glance.account)
        for one in waiting {
            switch one.change {
            case .added(let entry): if counted.contains(entry.id) || entry.day < glance.day.adding(-7) { remove(one) }
            case .removed(let id):
                // The phone has taken it back, so the drink itself mustn't come back either.
                guard !counted.contains(id), glance.writtenAt > one.at else { continue }
                remove(one)
                for case .added(let entry) in waiting.map(\.change) where entry.id == id { remove(Waiting(account: glance.account, change: .added(entry))) }
            }
        }
        save(glance)
    }

    private func all() -> [Waiting] {
        ((try? FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)) ?? []).compactMap { read($0) as Waiting? }.sorted { $0.at < $1.at }
    }
    private func read<Value: Decodable>(_ file: URL) -> Value? { (try? Data(contentsOf: file)).flatMap { try? LogCoding.decoder().decode(Value.self, from: $0) } }
    private func write(_ value: some Encodable, to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? LogCoding.encoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private func remove(_ file: URL) { try? FileManager.default.removeItem(at: file) }
}

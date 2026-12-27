import Foundation
import Observation
import UserNotifications

/// How this person wants their weeks planned. Kept on this phone.
struct PlanChoices: Codable, Equatable, Sendable {
    var slots = ["Dinner"], servings = 2.0
    /// Names the server knows, like "dairy", and anything typed in.
    var avoid: [String] = []
    /// 1 is Sunday, as in Apple's calendars.
    var firstWeekday = 2
    var makesWeeks = true
    /// What this person enjoys, in their own words. Claude reads it when it looks for recipes.
    var tastes = ""
    /// How many recipes in each set are new ones Claude finds. None means only saved recipes.
    var newRecipes = 3

    static let slotNames = ["Breakfast", "Lunch", "Dinner"]
    static let commonFoods = ["vegetarian", "vegan", "pork", "beef", "fish", "shellfish", "dairy", "eggs", "gluten", "nuts", "peanuts", "soy"]
}

extension PlanChoices {
    /// Choices saved by an earlier version have fewer answers. The missing ones start as usual.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        slots = try c.decodeIfPresent([String].self, forKey: .slots) ?? slots
        servings = try c.decodeIfPresent(Double.self, forKey: .servings) ?? servings
        avoid = try c.decodeIfPresent([String].self, forKey: .avoid) ?? avoid
        firstWeekday = try c.decodeIfPresent(Int.self, forKey: .firstWeekday) ?? firstWeekday
        makesWeeks = try c.decodeIfPresent(Bool.self, forKey: .makesWeeks) ?? makesWeeks
        tastes = try c.decodeIfPresent(String.self, forKey: .tastes) ?? tastes
        newRecipes = try c.decodeIfPresent(Int.self, forKey: .newRecipes) ?? newRecipes
    }
}

/// One set of meals, from its first day through its last. `week` is the week it belongs to.
struct PlanPeriod: Codable, Equatable, Sendable {
    var week: Day, from: Day, through: Day
    var days: Int { max(1, Int((through.date.timeIntervalSince(from.date) / 86400).rounded()) + 1) }

    /// The set to make now. A new week is ready two days early, in time for shopping.
    static func current(today: Day, firstWeekday: Int, finished: Day?) -> PlanPeriod {
        let ahead = today.adding(2), back = (Calendar(identifier: .gregorian).component(.weekday, from: ahead.date) - firstWeekday + 7) % 7
        let week = ahead.adding(-back)
        // Someone who had last week's set starts with the new week. Anyone else starts today.
        return PlanPeriod(week: week, from: finished == week.adding(-7) ? max(week, today) : today, through: week.adding(6))
    }
}

/// What the planner keeps between launches.
struct SavedPlanner: Codable, Equatable, Sendable {
    struct Proposal: Codable, Equatable, Sendable {
        var period: PlanPeriod, week: WeekSuggestion
        /// Kept the same when saving is tried again, so the week can't be added twice.
        var saveID = UUID().uuidString
    }
    /// Missing until the person answers the questions.
    var choices: PlanChoices?
    var quiz: GoalQuiz?
    var proposal: Proposal?
    /// The last week that was used or turned down.
    var finished: Day?
    /// New recipes offered before, so later weeks bring others.
    var shown: [ShownRecipe]?
}
struct ShownRecipe: Codable, Equatable, Sendable { var url: String, title: String }

/// Makes a set of meals for each week and holds it, on this phone, until the person says yes.
@MainActor @Observable
final class MealPlanner {
    private(set) var saved = SavedPlanner()
    private(set) var isPreparing = false
    private(set) var problem: String?
    /// Claude is looking for this set's new recipes. The rest of the set can be used meanwhile.
    private(set) var isFinding = false
    private(set) var findingProblem: String?

    @ObservationIgnored private let server: CookbookServer
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var account: String?

    init(server: CookbookServer, folder: URL) { (self.server, self.folder) = (server, folder) }

    func open(_ userID: String) {
        account = userID
        saved = (try? Data(contentsOf: file(userID))).flatMap { try? JSONDecoder().decode(SavedPlanner.self, from: $0) } ?? SavedPlanner()
        (problem, findingProblem) = (nil, nil)
    }
    func close() {
        (account, saved, isPreparing, problem) = (nil, SavedPlanner(), false, nil)
        (isFinding, findingProblem) = (false, nil)
    }
    func remove(_ userID: String) { try? FileManager.default.removeItem(at: file(userID)) }

    func save(_ choices: PlanChoices, quiz: GoalQuiz? = nil) {
        let old = saved.choices
        saved.choices = choices
        if let quiz { saved.quiz = quiz }
        // A set made for other wishes no longer fits.
        if old != choices { saved.proposal = nil }
        write()
    }

    /// The set to look over, without days that passed, meals someone planned meanwhile, or recipes that are gone.
    func proposal(in library: RecipeLibrary, today: Day = .today) -> WeekSuggestion? {
        guard var week = saved.proposal?.week else { return nil }
        week.tidy(library, today: today)
        return week.dinners.isEmpty ? nil : week
    }
    /// Makes this week's set, once, when it is time.
    func prepareIfNeeded(goals: Goals, today: Day = .today) async {
        guard let choices = saved.choices, choices.makesWeeks else { return }
        let period = PlanPeriod.current(today: today, firstWeekday: choices.firstWeekday, finished: saved.finished)
        guard saved.finished != period.week, saved.proposal?.period.week != period.week else { return }
        await prepare(period, goals: goals)
        await findNewRecipes(goals: goals)
    }
    /// Makes a set for the open days of the next week, because the person asked.
    /// The new recipes follow on their own, because looking for them can take a minute or two.
    func prepareNow(goals: Goals, today: Day = .today) async {
        let choices = saved.choices ?? PlanChoices()
        var period = PlanPeriod.current(today: today, firstWeekday: choices.firstWeekday, finished: nil)
        if period.days < 7 { period.through = today.adding(6) }
        await prepare(period, goals: goals)
        if saved.proposal?.period == period { Task { await findNewRecipes(goals: goals) } }
    }
    /// Asks Claude once for new recipes and puts them in the set. Each search costs a little,
    /// so when it fails it waits for the person to try again.
    func findNewRecipes(goals: Goals) async {
        guard !isFinding, let account, let choices = saved.choices, choices.newRecipes > 0, let start = saved.proposal else { return }
        (isFinding, findingProblem) = (true, nil)
        defer { if account == self.account { isFinding = false } }
        do {
            let found = try await server.findWeek(goals: goals, choices: choices, shown: saved.shown ?? [])
            guard account == self.account else { return }
            saved.shown = Array(((saved.shown ?? []) + found.map { ShownRecipe(url: $0.recipe.sourceUrl, title: $0.recipe.title) }).suffix(60))
            // The set may have been used, turned down or made again meanwhile.
            guard var proposal = saved.proposal, proposal.period == start.period, saved.choices == choices else { return write() }
            // A meal the person changed while Claude looked stays as they left it.
            proposal.week.add(found, over: start.week, slots: choices.slots, servings: choices.servings, period: start.period)
            proposal.saveID = UUID().uuidString
            saved.proposal = proposal
            write()
        } catch {
            guard account == self.account else { return }
            findingProblem = CookbookServer.explain(error)
        }
    }
    private func prepare(_ period: PlanPeriod, goals: Goals) async {
        guard !isPreparing, let account else { return }
        isPreparing = true
        (problem, findingProblem) = (nil, nil)
        do {
            let week = try await server.suggestWeek(from: period.from, days: period.days, goals: goals, choices: saved.choices ?? PlanChoices())
            guard account == self.account else { return }
            saved.proposal = .init(period: period, week: week)
            write()
        } catch {
            guard account == self.account else { return }
            problem = CookbookServer.explain(error)
        }
        isPreparing = false
    }
    func edit(_ change: (inout WeekSuggestion) -> Void) {
        guard var proposal = saved.proposal else { return }
        change(&proposal.week)
        proposal.saveID = UUID().uuidString
        saved.proposal = proposal
        write()
    }
    /// The set was used, or this week isn't wanted.
    func finish() {
        if let week = saved.proposal?.period.week { saved.finished = max(week, saved.finished ?? week) }
        saved.proposal = nil
        write()
    }

    private func file(_ userID: String) -> URL { folder.appending(path: "planner-\(userID.filter { $0.isLetter || $0.isNumber || $0 == "-" }).json") }
    private func write() {
        guard let account else { return }
        try? CookbookFiles.prepare(folder)
        try? JSONEncoder().encode(saved).write(to: file(account), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// A weekly note that the next week's meals are ready to look over. Off until the person turns it on.
@MainActor enum WeekReminder {
    private static let key = "remindsWeek", name = "week-ready"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Returns whether it is on afterwards. Apple asks the person first, and they may say no.
    static func turn(on: Bool, firstWeekday: Int) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let allowed = on ? (try? await center.requestAuthorization(options: [.alert])) ?? false : false
        UserDefaults.standard.set(allowed, forKey: key)
        center.removePendingNotificationRequests(withIdentifiers: [name])
        guard allowed else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Next week’s meals"
        content.body = "A new set is ready to look over."
        try? await center.add(UNNotificationRequest(identifier: name, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: time(firstWeekday: firstWeekday), repeats: true)))
        return true
    }
    /// Ten in the morning, two days before the week starts.
    nonisolated static func time(firstWeekday: Int) -> DateComponents { DateComponents(hour: 10, weekday: (firstWeekday + 4) % 7 + 1) }
}

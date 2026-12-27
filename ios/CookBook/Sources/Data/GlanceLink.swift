import Foundation
import WidgetKit

/// Keeps the widgets and the watch in step with the log, and takes in what was added there.
@MainActor final class GlanceLink {
    private let box: GlanceBox
    private var watch: WatchTalk?
    private var last: Glance?
    weak var kitchen: Kitchen?

    init(box: GlanceBox) { self.box = box }

    /// Starts listening to the watch. Called as the app launches, because the watch can wake it in the background.
    func listen() {
        guard watch == nil else { return }
        let box = box
        watch = WatchTalk(waiting: { [weak self] one in
            // Kept first, so nothing is lost if the app is stopped before it opens the log.
            box.add(one)
            Task { @MainActor in
                await self?.kitchen?.start()
                self?.takeWaiting()
            }
        }, ready: { [weak self] in Task { @MainActor in self?.watch?.send(self?.last) } })
    }

    /// Moves water added on a widget or the watch into the log. The ids stay the same, so nothing is counted twice.
    func takeWaiting() {
        guard let kitchen, let account = kitchen.account else { return }
        let waiting = box.waiting(for: account)
        guard !waiting.isEmpty else { return }
        kitchen.diary.take(waiting)
        write()
        waiting.forEach(box.remove)
    }

    func write() {
        guard let kitchen, let account = kitchen.account else { return }
        var new = kitchen.glance(for: account)
        new.writtenAt = last?.writtenAt ?? .distantPast
        guard new != last else { return }
        new.writtenAt = .now
        save(new)
    }
    func clear() { if box.load() != nil || last != nil { save(nil) } }
    private func save(_ glance: Glance?) {
        last = glance
        box.save(glance)
        WidgetCenter.shared.reloadAllTimelines()
        watch?.send(glance)
    }
}

extension Kitchen {
    func glance(for account: String) -> Glance {
        let totals = DayTotals(day: .today, entries: diary.entries(on: .today)), movement = movement(on: .today)
        let drinks = totals.entries.compactMap { entry in entry.drink.flatMap { $0.countsAsWater ? Glance.Drink(id: entry.id, milliliters: $0.milliliters) : nil } }
        return Glance(account: account, day: .today, amounts: totals.amounts, goals: goals(on: .today), water: totals.waterMilliliters, drinks: drinks,
                      steps: movement.steps, readsSteps: health.isOn(.steps), exerciseMinutes: movement.minutes, dinner: tonight?.title)
    }
    /// Tonight's planned dinner, until this person has logged it.
    var tonight: Recipe? { plannedDinner(on: .today).flatMap { library.byID[$0.recipeId] } }
    func plannedDinner(on day: Day) -> PlannedMeal? { planned(.dinner, on: day) }
    /// A meal on the shared plan, until this person has logged it.
    func planned(_ meal: Meal, on day: Day) -> PlannedMeal? {
        let eaten = Set(diary.entries(on: day).compactMap(\.food?.recipeID))
        return library.plan.first { $0.date == day.text && $0.slot == meal.name && !eaten.contains($0.recipeId) && library.byID[$0.recipeId] != nil }
    }
}

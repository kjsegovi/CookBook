import EventKit
import Foundation

/// Every read and write goes through here, and only ever touches the list named
/// exactly "CookBook Test". Real grocery lists are out of reach by design.
@MainActor
final class TestList: ObservableObject {
    nonisolated static let name = "CookBook Test"
    /// Put in the notes of reminders this trial adds, so it can find and remove only its own.
    nonisolated static let marker = "cookbook-trial:"
    nonisolated static let samples = ["Milk", "Bananas", "Chicken thighs", "Sourdough bread", "Frozen peas"]

    struct Item: Identifiable, Equatable {
        let id: String, title: String, done: Bool, ours: Bool
    }
    enum Problem: LocalizedError {
        case noList, severalLists, gone
        var errorDescription: String? {
            switch self {
            case .noList: "There is no Reminders list named “\(TestList.name)”."
            case .severalLists: "More than one list is named “\(TestList.name)”. Rename or delete the extra one."
            case .gone: "That reminder is no longer in the test list."
            }
        }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var access = EKEventStore.authorizationStatus(for: .reminder)
    @Published private(set) var listFound = false
    @Published var message: String?

    private let store = EKEventStore()
    let log = TrialLog.shared
    var storeObject: EKEventStore { store }

    func requestAccess() async {
        do {
            let granted = try await store.requestFullAccessToReminders()
            store.reset()
            log.add(granted ? "Reminders access allowed" : "Reminders access refused")
        } catch { message = error.localizedDescription }
        access = EKEventStore.authorizationStatus(for: .reminder)
        await refresh(reason: "after asking for access")
    }

    func refresh(reason: String) async {
        access = EKEventStore.authorizationStatus(for: .reminder)
        guard access == .fullAccess else { return }
        do {
            let list = try testList()
            listFound = true
            let before = items
            items = await fetch(list)
            let done = items.filter(\.done).count
            if before != items || reason.hasPrefix("background") {
                log.add("Read \(items.count) items, \(done) checked (\(reason))")
            }
        } catch {
            items = []
            listFound = !(error is Problem)
            if case Problem.severalLists = error { message = error.localizedDescription }
            if reason.hasPrefix("background") { log.add("Could not read the list (\(reason))") }
        }
    }

    func setDone(_ item: Item, _ done: Bool) async {
        await change("\(done ? "Checked" : "Unchecked") \(item.title) here") { list in
            guard let reminder = self.store.calendarItem(withIdentifier: item.id) as? EKReminder,
                  reminder.calendar.calendarIdentifier == list.calendarIdentifier else { throw Problem.gone }
            reminder.isCompleted = done
            try self.store.save(reminder, commit: true)
        }
    }

    func addSamples() async {
        let existing = Set(items.map(\.title))
        let missing = Self.samples.filter { !existing.contains($0) }
        await change("Added \(missing.count) sample groceries") { list in
            for title in missing {
                let reminder = EKReminder(eventStore: self.store)
                reminder.calendar = list
                reminder.title = title
                reminder.notes = "From CookBook trial\n\(Self.marker)\(title.lowercased().replacingOccurrences(of: " ", with: "-")):end"
                try self.store.save(reminder, commit: false)
            }
            try self.store.commit()
        }
    }

    /// Removes only reminders carrying this trial's marker, inside the test list.
    func removeSamples() async {
        let ours = items.filter(\.ours).map(\.id)
        await change("Removed \(ours.count) sample groceries") { list in
            for id in ours {
                guard let reminder = self.store.calendarItem(withIdentifier: id) as? EKReminder,
                      reminder.calendar.calendarIdentifier == list.calendarIdentifier else { continue }
                try self.store.remove(reminder, commit: false)
            }
            try self.store.commit()
        }
    }

    /// For the simulator. On a real phone, make the list in Reminders so it can be a shared Grocery list.
    func createList() async {
        do {
            guard (try? testList()) == nil else { return }
            guard let source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first(where: { $0.sourceType == .local }) else { throw Problem.noList }
            let list = EKCalendar(for: .reminder, eventStore: store)
            list.title = Self.name
            list.source = source
            try store.saveCalendar(list, commit: true)
            log.add("Created the test list")
        } catch { message = error.localizedDescription }
        await refresh(reason: "after creating the list")
    }

    private func change(_ summary: String, _ work: (EKCalendar) throws -> Void) async {
        do { try work(testList()); log.add(summary) }
        catch { store.reset(); message = error.localizedDescription }
        await refresh(reason: "after a change here")
    }

    private func testList() throws -> EKCalendar {
        let matches = store.calendars(for: .reminder).filter { $0.title == Self.name }
        guard let list = matches.first else { throw Problem.noList }
        guard matches.count == 1 else { throw Problem.severalLists }
        return list
    }

    private func fetch(_ list: EKCalendar) async -> [Item] {
        await withCheckedContinuation { done in
            store.fetchReminders(matching: store.predicateForReminders(in: [list])) { found in
                let items = (found ?? []).map {
                    Item(id: $0.calendarItemIdentifier, title: $0.title ?? "", done: $0.isCompleted, ours: $0.notes?.contains(Self.marker) ?? false)
                }
                done.resume(returning: items.sorted { ($0.done ? 1 : 0, $0.title) < ($1.done ? 1 : 0, $1.title) })
            }
        }
    }
}

/// What happened and when, kept across launches so background refreshes can be counted later.
@MainActor
final class TrialLog: ObservableObject {
    static let shared = TrialLog()
    struct Entry: Codable, Identifiable { var id = UUID(); let at: Date; let text: String }
    @Published private(set) var entries: [Entry]

    private init() {
        entries = UserDefaults.standard.data(forKey: "log").flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }
    func add(_ text: String) {
        entries = Array(([Entry(at: .now, text: text)] + entries).prefix(200))
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: "log")
    }
    var backgroundRuns: Int { entries.filter { $0.text.contains("(background") }.count }
}

import SwiftUI

@main
struct CookBookApp: App {
    @State private var kitchen: Kitchen
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let kitchen = Kitchen()
        kitchen.glances.listen()
        _kitchen = State(initialValue: kitchen)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(kitchen)
                .task { await kitchen.start() }
                .onOpenURL { Wayfinder.shared.place = AppPlace(url: $0) }
                .onReceive(NotificationCenter.default.publisher(for: .waitingChanged)) { _ in kitchen.glances.takeWaiting() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                kitchen.glances.takeWaiting()
                Task {
                    await kitchen.refresh()
                    await kitchen.planWeek()
                }
                Task { await kitchen.diary.sync() }
                Task { await kitchen.health.refresh() }
                kitchen.health.send(kitchen.diary.log)
                Task { if kitchen.phase == .open { await WaterReminder.plan(for: kitchen.diary.log) } }
            }
        }
    }
}

struct RootView: View {
    @Environment(Kitchen.self) private var kitchen

    var body: some View {
        switch kitchen.phase {
        case .starting: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(.paper)
        case .signedOut: SignInScreen()
        case .open: MainTabs()
        }
    }
}

private struct MainTabs: View {
    private enum Choice { case today, plan, groceries, progress, add }
    @State private var choice = Choice.today
    /// The day Today shows. The + adds to it.
    @State private var day = Day.today
    @State private var isAdding = false

    /// The + sits with the tabs but opens Add food over the page someone is on.
    private var selection: Binding<Choice> {
        Binding(get: { choice }, set: { new in if new == .add { isAdding = true } else { choice = new } })
    }
    var body: some View {
        TabView(selection: selection) {
            Tab("Today", systemImage: "house", value: Choice.today) { TodayScreen(day: $day) }
            Tab("Plan", systemImage: "calendar", value: Choice.plan) { PlanScreen() }
            Tab("Groceries", systemImage: "cart", value: Choice.groceries) { GroceriesScreen() }
            Tab("Progress", systemImage: "chart.bar", value: Choice.progress) { ProgressScreen() }
            // The search place is a round button apart from the other tabs.
            Tab(value: Choice.add, role: .search) { Color.paper } label: { Label { Text("Add food") } icon: { Image(uiImage: Self.plus) } }
        }
        .sheet(isPresented: $isAdding) { AddFoodScreen(day: choice == .today ? day : .today, meal: .at()) }
        // Widgets lead to Today, which opens the right step from there.
        .onChange(of: Wayfinder.shared.place, initial: true) { _, place in if place != nil { isAdding = false; choice = .today } }
    }
    /// Blue whichever tab is chosen.
    private static let plus = UIImage(systemName: "plus.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .medium)
        .applying(UIImage.SymbolConfiguration(paletteColors: [.white, .action])))?.withRenderingMode(.alwaysOriginal) ?? UIImage()
}

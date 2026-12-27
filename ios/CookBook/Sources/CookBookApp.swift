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
    private enum Choice { case today, plan, recipes, shop, progress }
    @State private var choice = Choice.today
    var body: some View {
        TabView(selection: $choice) {
            Tab("Today", systemImage: "sun.max", value: Choice.today) { TodayScreen() }
            Tab("Plan", systemImage: "calendar", value: Choice.plan) { PlanScreen() }
            Tab("Recipes", systemImage: "book", value: Choice.recipes) { LibraryScreen() }
            Tab("Shop", systemImage: "cart", value: Choice.shop) { ShopScreen() }
            Tab("Progress", systemImage: "chart.line.uptrend.xyaxis", value: Choice.progress) { ProgressScreen() }
        }
        // Widgets lead to Today, which opens the right step from there.
        .onChange(of: Wayfinder.shared.place, initial: true) { _, place in if place != nil { choice = .today } }
    }
}

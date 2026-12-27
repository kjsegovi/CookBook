import SwiftUI

@main
struct CookBookApp: App {
    @State private var kitchen = Kitchen()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(kitchen)
                .task { await kitchen.start() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await kitchen.refresh() }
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
    var body: some View {
        TabView {
            Tab("Today", systemImage: "sun.max") { TodayScreen() }
            Tab("Recipes", systemImage: "book") { LibraryScreen() }
            Tab("Progress", systemImage: "chart.line.uptrend.xyaxis") { ProgressScreen() }
        }
    }
}

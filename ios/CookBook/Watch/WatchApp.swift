import SwiftUI
import WatchKit
import WidgetKit

@main
struct HealthyWatchApp: App {
    @State private var day = WatchDay()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup { WatchScreen().environment(day) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { day.reload() } else if phase == .background { WatchDay.planCatchUp() }
            }
            // Sends water added on the watch face, even when this app isn't opened.
            .backgroundTask(.appRefresh("catchUp")) {
                await day.reload()
                await WatchDay.planCatchUp()
            }
    }
}

/// Today on the watch. It works alone and catches up when the iPhone is near.
@MainActor @Observable final class WatchDay {
    private(set) var glance: Glance?
    /// The water added last, for Undo.
    private(set) var lastAdded: Waiting?
    @ObservationIgnored private let box = GlanceBox.shared
    @ObservationIgnored private var talk: WatchTalk?

    init() {
        let box = box
        glance = box.current()
        talk = WatchTalk(received: { [weak self] glance in
            if glance.account.isEmpty { box.save(nil) } else { box.receive(glance) }
            Task { @MainActor in self?.reload() }
        }, ready: { [weak self] in Task { @MainActor in self?.reload() } })
    }

    func reload() {
        glance = box.current()
        if let lastAdded, lastAdded.account != glance?.account { self.lastAdded = nil }
        WidgetCenter.shared.reloadAllTimelines()
        if let account = glance?.account { talk?.send(box.waiting(for: account)) }
    }
    func add(_ milliliters: Double) {
        lastAdded = box.addWater(milliliters)
        reload()
    }
    func undo() {
        guard let lastAdded, case .added(let entry) = lastAdded.change else { return }
        // The phone may have it already, so taking it back is sent as well.
        box.add(Waiting(account: lastAdded.account, change: .removed(entry.id)))
        self.lastAdded = nil
        reload()
    }
    static func planCatchUp() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: .now.addingTimeInterval(1800), userInfo: "catchUp" as NSString) { _ in }
    }
}
extension LoggedDrink { var amountText: String { Units().volumeText(milliliters) } }

struct WatchScreen: View {
    @Environment(WatchDay.self) private var day
    /// In ounces or tens of milliliters, turned with the crown.
    @State private var size = Units().isUS ? 8.0 : 25.0
    private let units = Units()
    private var milliliters: Double { units.isUS ? units.milliliters(size.rounded()) : size.rounded() * 10 }

    var body: some View {
        if let glance = day.glance {
            TabView {
                water(glance)
                calories(glance)
                rest(glance)
            }
            .tabViewStyle(.verticalPage)
        } else {
            ContentUnavailableView("Not signed in", systemImage: "iphone", description: Text("Open HealthyTracking on your iPhone and sign in."))
        }
    }

    private func water(_ glance: Glance) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                WaterGlass(share: glance.water / (glance.waterGoal ?? units.milliliters(units.isUS ? 64 : 2000))).frame(width: 44, height: 58)
                VStack(alignment: .leading, spacing: 0) {
                    Text(units.volumeText(glance.water)).font(.heading(.title2)).foregroundStyle(.water).contentTransition(.numericText())
                    if let goal = glance.waterGoal { Text("of \(units.volumeText(goal))").font(.footnote).foregroundStyle(.secondary) }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if let added = day.lastAdded, case .added(let entry) = added.change, let drink = entry.drink {
                HStack {
                    Text("Added \(drink.amountText)").font(.footnote)
                    Spacer()
                    Button("Undo") { withAnimation { day.undo() } }.font(.footnote.weight(.semibold)).buttonStyle(.plain).foregroundStyle(.water)
                }
                .padding(.horizontal, 4)
            }
            Button {
                withAnimation { day.add(milliliters) }
                WKInterfaceDevice.current().play(.success)
            } label: { Label(units.volumeText(milliliters), systemImage: "plus").font(.headline).frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Color(red: 0.18, green: 0.42, blue: 0.94))
                .accessibilityLabel("Add \(units.volumeText(milliliters)) of water").accessibilityHint("Turn the crown to change the amount")
        }
        .padding(.horizontal, 6)
        .focusable()
        .digitalCrownRotation($size, from: units.isUS ? 1 : 5, through: units.isUS ? 40 : 120, by: units.isUS ? 1 : 5, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .animation(.default, value: glance.water)
        .navigationTitle("Water")
    }
    private func calories(_ glance: Glance) -> some View {
        let goal = glance.goals[.calories].map { max($0, glance.goals.caloriesAtMost ?? $0) }, left = goal.map { $0 - glance.calories }
        return Ring(share: GoalBar.share(glance.calories, of: goal), width: 12)
            .overlay {
                VStack(spacing: 0) {
                    Text(Nutrient.calories.text(left.map(abs) ?? glance.calories)).font(.heading(.title)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(left.map { $0 < 0 ? "cal over" : "cal left" } ?? "calories").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .padding(4)
            .accessibilityElement(children: .combine)
            .navigationTitle("Calories")
    }
    private func rest(_ glance: Glance) -> some View {
        List {
            LabeledContent("Calories", value: Nutrient.calories.text(glance.calories))
            LabeledContent("Steps", value: glance.steps.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "–")
            LabeledContent("Exercise", value: "\(glance.exerciseMinutes.formatted(.number.precision(.fractionLength(0)))) min")
            if let dinner = glance.dinner {
                VStack(alignment: .leading) { Text("Tonight").font(.footnote).foregroundStyle(.secondary); Text(dinner) }
            }
        }
    }
}

/// A glass that fills toward the day's goal.
struct WaterGlass: View {
    let share: Double
    var body: some View {
        GlassShape().fill(.water.opacity(0.2))
            .overlay { GeometryReader { space in Rectangle().fill(.water).frame(height: space.size.height * min(max(share, 0), 1)).frame(maxHeight: .infinity, alignment: .bottom) }.clipShape(GlassShape()) }
            .overlay { GlassShape().stroke(.water, lineWidth: 2.5) }
            .accessibilityHidden(true)
    }
}
private struct GlassShape: Shape {
    func path(in rect: CGRect) -> Path {
        let lean = rect.width * 0.14
        var path = Path()
        path.addLines([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX - lean, y: rect.maxY), CGPoint(x: rect.minX + lean, y: rect.maxY)])
        path.closeSubpath()
        return path
    }
}

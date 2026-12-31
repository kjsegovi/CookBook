import AppIntents
import SwiftUI
import WidgetKit

@main
struct HealthyWidgets: WidgetBundle {
    var body: some Widget {
        #if os(iOS)
        DayWidget()
        ScanControl()
        #endif
        WaterWidget()
        MovementWidget()
        CalorieWidget()
        DinnerWidget()
    }
}

struct GlanceEntry: TimelineEntry { let date: Date, glance: Glance? }

struct GlanceProvider: TimelineProvider {
    static let sample: Glance = {
        var goals = Goals()
        goals[.calories] = 2100; goals.waterMilliliters = Units().milliliters(64); goals.steps = 8000
        return Glance(account: "", day: .today, amounts: Amounts([.calories: 1130, .protein: 63, .carbs: 143, .fat: 31]), goals: goals,
                      water: Units().milliliters(40), steps: 6480, exerciseMinutes: 32, dinner: "Lemon chicken")
    }()
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: .now, glance: Self.sample) }
    func getSnapshot(in context: Context, completion: @escaping @Sendable (GlanceEntry) -> Void) {
        completion(GlanceEntry(date: .now, glance: GlanceBox.shared.current() ?? (context.isPreview ? Self.sample : nil)))
    }
    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<GlanceEntry>) -> Void) {
        Task {
            let now = Date.now, midnight = Calendar.current.startOfDay(for: Day.today.adding(1).date)
            guard var glance = GlanceBox.shared.current() else { return completion(Timeline(entries: [GlanceEntry(date: now, glance: nil)], policy: .never)) }
            if glance.readsSteps, let steps = await StepCount.today() { glance.steps = max(steps, glance.steps ?? 0) }
            // A new day starts empty at midnight, even if the app isn't opened.
            let entries = [GlanceEntry(date: now, glance: glance), GlanceEntry(date: midnight, glance: glance.on(Day(midnight)))]
            completion(Timeline(entries: entries, policy: .after(min(now.addingTimeInterval(glance.readsSteps ? 1800 : 6 * 3600), midnight.addingTimeInterval(60)))))
        }
    }
}

private extension View {
    func onPaper() -> some View { containerBackground(for: .widget) { Color.card } }
}
private struct SignedOut: View { var body: some View { Text("Open HealthyTracking to sign in").font(.footnote).foregroundStyle(.secondary) } }

// The day ----------------------------------------------------------------------
#if os(iOS)
struct DayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Day", provider: GlanceProvider()) { DayView(glance: $0.glance).containerBackground(for: .widget) { Color.card } }
            .configurationDisplayName("Today").description("Calories left, and quick ways to add food.").supportedFamilies([.systemMedium])
    }
}
struct DayView: View {
    let glance: Glance?
    var body: some View {
        if let glance {
            let goal = glance.goals[.calories].map { max($0, glance.goals.caloriesAtMost ?? $0) }
            VStack(spacing: 9) {
                Link(destination: AppPlace.today.url) {
                    VStack(spacing: 7) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            if let goal {
                                Text(Nutrient.calories.text(abs(goal - glance.calories))).font(.heading(.title2))
                                Text(glance.calories > goal ? "cal over" : "cal left").font(.footnote).foregroundStyle(.muted)
                                Spacer(minLength: 4)
                                Text("\(Nutrient.calories.text(glance.calories)) / \(Nutrient.calories.text(goal))").font(.footnote).foregroundStyle(.muted)
                            } else {
                                Text(Nutrient.calories.text(glance.calories)).font(.heading(.title2))
                                Text("calories").font(.footnote).foregroundStyle(.muted)
                                Spacer(minLength: 0)
                            }
                        }
                        GoalBar(share: GoalBar.share(glance.calories, of: goal), height: 6)
                        HStack(spacing: 10) {
                            ForEach(Nutrient.ringOrder) { nutrient in
                                VStack(spacing: 3) {
                                    HStack(spacing: 2) {
                                        Text(nutrient.name).fontWeight(.semibold).foregroundStyle(nutrient.color)
                                        Spacer(minLength: 0)
                                        Text(nutrient.text(glance.amounts[nutrient] ?? 0)).foregroundStyle(.muted)
                                    }
                                    .font(.caption2)
                                    GoalBar(share: GoalBar.share(glance.amounts[nutrient] ?? 0, of: glance.goals[nutrient]), tint: nutrient.color, height: 4)
                                }
                            }
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Color.primary)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: 8) {
                    shortcut("Search", "magnifyingglass", .search)
                    shortcut("Barcode", "barcode.viewfinder", .barcode)
                    shortcut("Photo", "camera", .photo)
                    shortcut("Tonight", "frying.pan", .tonight)
                }
            }
        } else { SignedOut() }
    }
    private func shortcut(_ name: String, _ symbol: String, _ place: AppPlace) -> some View {
        Link(destination: place.url) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.body).frame(height: 20)
                Text(name).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .foregroundStyle(.accent).background(.wash, in: .rect(cornerRadius: 12))
        }
    }
}

struct ScanControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Scan") { ControlWidgetButton(action: ScanFoodIntent()) { Label("Scan food", systemImage: "barcode.viewfinder") } }
            .displayName("Scan food").description("Opens the barcode scanner.")
    }
}
#endif

// Water ------------------------------------------------------------------------
struct WaterWidget: Widget {
    #if os(iOS)
    private let families: [WidgetFamily] = [.systemSmall, .accessoryRectangular, .accessoryCircular]
    #else
    private let families: [WidgetFamily] = [.accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline]
    #endif
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Water", provider: GlanceProvider()) { WaterView(glance: $0.glance) }
            .configurationDisplayName("Water").description("Water so far today. Add a glass without opening the app.").supportedFamilies(families)
    }
}
struct WaterView: View {
    let glance: Glance?
    @Environment(\.widgetFamily) private var family
    private let units = Units()
    private var drunk: Double { glance?.water ?? 0 }
    private var share: Double { min(drunk / (glance?.waterGoal ?? units.milliliters(units.isUS ? 64 : 2000)), 1) }
    /// The plan's two sizes: a glass and a can.
    private var sizes: [Double] { units.glasses.prefix(2).map(\.milliliters) }
    private var amount: String { units.volume(drunk).formatted(.number.precision(.fractionLength(0))) }
    private var of: String { glance?.waterGoal.map { "of " + units.volumeText($0) } ?? units.volumeName }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: share) { Image(systemName: "drop.fill") } currentValueLabel: { Text(amount) }
                .gaugeStyle(.accessoryCircular).tint(.water).containerBackground(for: .widget) {}
                .accessibilityLabel("Water").accessibilityValue("\(amount) \(of)")
        case .accessoryInline: Label("\(amount) \(of)", systemImage: "drop.fill")
        #if os(watchOS)
        case .accessoryCorner:
            Image(systemName: "drop.fill").foregroundStyle(.water).widgetLabel { ProgressView(value: share) { Text("Water") } currentValueLabel: { Text(amount) }.tint(.water) }.containerBackground(for: .widget) {}
        #endif
        case .accessoryRectangular: rectangle.containerBackground(for: .widget) {}
        default: small.onPaper()
        }
    }
    @ViewBuilder private var rectangle: some View {
        if glance != nil {
            #if os(watchOS)
            VStack(alignment: .leading, spacing: 4) {
                HStack { Label(amount, systemImage: "drop.fill").font(.headline).foregroundStyle(.water); Text(of).font(.caption2).foregroundStyle(.secondary) }
                HStack(spacing: 6) { ForEach(sizes, id: \.self) { size in Button("+\(units.volumeText(size))", intent: AddWaterIntent(milliliters: size)).font(.caption.weight(.semibold)) } }
            }
            #else
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Water", systemImage: "drop.fill").font(.caption)
                    Text("\(amount) \(of)").font(.headline).minimumScaleFactor(0.7).lineLimit(1)
                    ProgressView(value: share)
                }
                Button(intent: AddWaterIntent(milliliters: sizes[0])) { Image(systemName: "plus").font(.headline).padding(8).background(.quaternary, in: .circle) }
                    .buttonStyle(.plain).accessibilityLabel("Add \(units.volumeText(sizes[0])) of water")
            }
            #endif
        } else { SignedOut() }
    }
    @ViewBuilder private var small: some View {
        if glance != nil {
            VStack(alignment: .leading, spacing: 4) {
                Label("Water", systemImage: "drop.fill").font(.caption.weight(.semibold)).foregroundStyle(.water)
                Text("\(amount) \(units.volumeName)").font(.heading(.title2)).lineLimit(1).minimumScaleFactor(0.7)
                if let goal = glance?.waterGoal {
                    Text("of \(units.volumeText(goal))").font(.caption).foregroundStyle(.muted)
                    ProgressView(value: share).tint(.water).accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    ForEach(sizes, id: \.self) { size in
                        Button(intent: AddWaterIntent(milliliters: size)) {
                            Text("+\(units.volumeText(size))").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity).padding(.vertical, 8).foregroundStyle(.water).background(.waterWash, in: .rect(cornerRadius: 10))
                        }
                        .buttonStyle(.plain).accessibilityLabel("Add \(units.volumeText(size)) of water")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else { SignedOut() }
    }
}

// Movement ----------------------------------------------------------------------
struct MovementWidget: Widget {
    #if os(iOS)
    private let families: [WidgetFamily] = [.systemSmall, .accessoryCircular]
    #else
    private let families: [WidgetFamily] = [.accessoryCircular, .accessoryCorner, .accessoryInline]
    #endif
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Movement", provider: GlanceProvider()) { MovementView(glance: $0.glance) }
            .configurationDisplayName("Movement").description("Steps and exercise today.").supportedFamilies(families)
    }
}
struct MovementView: View {
    let glance: Glance?
    @Environment(\.widgetFamily) private var family
    private var steps: String { glance?.steps.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "–" }
    private var share: Double { min((glance?.steps ?? 0) / (glance?.goals.steps ?? 10_000), 1) }
    private var brief: String { glance?.steps.map { $0.formatted(.number.notation(.compactName).precision(.significantDigits(1...2))) } ?? "–" }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: share) { Image(systemName: "shoeprints.fill") } currentValueLabel: { Text(brief) }
                .gaugeStyle(.accessoryCircular).tint(.move).containerBackground(for: .widget) {}
                .accessibilityLabel("Steps").accessibilityValue(steps)
        case .accessoryInline: Label("\(steps) steps", systemImage: "shoeprints.fill")
        #if os(watchOS)
        case .accessoryCorner:
            Image(systemName: "shoeprints.fill").foregroundStyle(.move).widgetLabel { ProgressView(value: share) { Text("Steps") } currentValueLabel: { Text(brief) }.tint(.move) }.containerBackground(for: .widget) {}
        #endif
        default:
            VStack(alignment: .leading, spacing: 4) {
                Label("Movement", systemImage: "shoeprints.fill").font(.caption.weight(.semibold)).foregroundStyle(.move)
                Text(steps).font(.heading(.title2)).lineLimit(1).minimumScaleFactor(0.7)
                Text(glance?.goals.steps.map { "of \($0.formatted(.number.precision(.fractionLength(0)))) steps" } ?? "steps").font(.caption).foregroundStyle(.muted)
                if glance?.goals.steps != nil { ProgressView(value: share).tint(.move).accessibilityHidden(true) }
                Spacer(minLength: 0)
                Label("\((glance?.exerciseMinutes ?? 0).formatted(.number.precision(.fractionLength(0)))) min exercise", systemImage: "stopwatch").font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(AppPlace.movement.url)
            .onPaper()
        }
    }
}

// Calories and dinner -------------------------------------------------------------
struct CalorieWidget: Widget {
    #if os(iOS)
    private let families: [WidgetFamily] = [.accessoryCircular]
    #else
    private let families: [WidgetFamily] = [.accessoryCircular, .accessoryCorner, .accessoryInline]
    #endif
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Calories", provider: GlanceProvider()) { CalorieView(glance: $0.glance) }
            .configurationDisplayName("Calories").description("Calories left today.").supportedFamilies(families)
    }
}
struct CalorieView: View {
    let glance: Glance?
    @Environment(\.widgetFamily) private var family
    private var goal: Double? { glance?.goals[.calories].map { max($0, glance?.goals.caloriesAtMost ?? $0) } }
    private var isOver: Bool { goal.map { (glance?.calories ?? 0) > $0 } ?? false }
    /// What is left, or what was eaten when there is no goal.
    private var text: String { Nutrient.calories.text(goal.map { abs($0 - (glance?.calories ?? 0)) } ?? glance?.calories ?? 0) }
    private var name: String { goal == nil ? "calories" : isOver ? "calories over" : "calories left" }
    private var share: Double { min((glance?.calories ?? 0) / (goal ?? 2000), 1) }
    var body: some View {
        switch family {
        case .accessoryInline: Label("\(text) \(name)", systemImage: "fork.knife")
        #if os(watchOS)
        case .accessoryCorner:
            Image(systemName: "fork.knife").foregroundStyle(.accent).widgetLabel { ProgressView(value: share) { Text(name.capitalized) } currentValueLabel: { Text(text) }.tint(.accent) }.containerBackground(for: .widget) {}
        #endif
        default:
            Gauge(value: share) { Image(systemName: "fork.knife") } currentValueLabel: { Text(text) }
                .gaugeStyle(.accessoryCircular).tint(.accent).containerBackground(for: .widget) {}
                .accessibilityLabel(name.capitalized).accessibilityValue(text)
        }
    }
}

struct DinnerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Dinner", provider: GlanceProvider()) { entry in
            VStack(alignment: .leading, spacing: 2) {
                Label("Tonight", systemImage: "fork.knife").font(.caption)
                Text(entry.glance?.dinner ?? "Nothing planned").font(.headline).lineLimit(1)
                if entry.glance?.dinner != nil { Text("Tap to log it once you’ve eaten").font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(AppPlace.tonight.url)
            .containerBackground(for: .widget) {}
        }
        .configurationDisplayName("Tonight’s dinner").description("The dinner on your shared plan.").supportedFamilies([.accessoryRectangular])
    }
}

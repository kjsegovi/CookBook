import SwiftUI

extension View {
    /// A white card on the grey page.
    func card(_ padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading).background(.card, in: .rect(cornerRadius: 16))
    }
    /// The page behind the main screens: pale blue at the top, then grey.
    func onSky() -> some View {
        background {
            LinearGradient(colors: [.sky, .paper], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45)).ignoresSafeArea()
        }
    }
}

/// A heading above a group of cards, with an optional link at its end.
struct CardsTitle: View {
    let title: String
    var link: String?
    var open: () -> Void = {}
    init(_ title: String, link: String? = nil, open: @escaping () -> Void = {}) { (self.title, self.link, self.open) = (title, link, open) }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.heading(.title3)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let link { Button(link, action: open).font(.subheadline.weight(.semibold)).buttonStyle(.borderless) }
        }
        .padding(.top, 8)
    }
}

/// Tabs inside a page, underlined, that scroll sideways when they don't fit.
struct TabStrip<Choice: Hashable>: View {
    let choices: [Choice], name: (Choice) -> String
    @Binding var selection: Choice
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(choices, id: \.self) { choice in
                    let isSelected = choice == selection
                    Button { selection = choice } label: {
                        Text(name(choice)).font(.subheadline.weight(isSelected ? .bold : .regular)).foregroundStyle(Color.primary)
                            .padding(.vertical, 10)
                            .overlay(alignment: .bottom) { if isSelected { Rectangle().fill(Color.primary).frame(height: 2.5) } }
                            .frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

/// Calories in a ring, and each macro's share, amount and name.
struct RingAndMacros: View {
    let amounts: Amounts
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        let shares = amounts.macroShares
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Ring(macrosOf: amounts, width: 7).frame(width: 92, height: 92)
                .overlay {
                    VStack(spacing: 0) {
                        Text(amounts[.calories].map(Nutrient.calories.text) ?? "–").font(.heading(.title3)).minimumScaleFactor(0.5).lineLimit(1)
                        Text("cal").font(.caption)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge).padding(14)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Calories").accessibilityValue(amounts[.calories].map(Nutrient.calories.text) ?? "Not listed")
            ForEach(Nutrient.ringOrder) { nutrient in
                VStack(alignment: textSize.isAccessibilitySize ? .leading : .center, spacing: 3) {
                    Text((shares[nutrient] ?? 0).formatted(.percent.precision(.fractionLength(0)))).font(.caption.weight(.semibold)).foregroundStyle(nutrient.color)
                    Text(amounts[nutrient].map(nutrient.text) ?? "–").font(.headline)
                    Text(nutrient.name).font(.footnote).foregroundStyle(.muted)
                }
                .frame(maxWidth: textSize.isAccessibilitySize ? nil : .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(nutrient.name)
                .accessibilityValue(amounts[nutrient].map { "\(nutrient.text($0)), \((shares[nutrient] ?? 0).formatted(.percent.precision(.fractionLength(0)))) of the calories" } ?? "Not listed")
            }
        }
        .padding(.vertical, 6)
    }
}

/// The day at the top of a page. Opens the choice of another day.
struct DayMenu: View {
    @Binding var day: Day
    var font = Font.heading(.largeTitle)
    @State private var isChoosing = false
    var body: some View {
        Menu {
            Button("Today") { day = .today }
            Button("Yesterday") { day = Day.today.adding(-1) }
            Button("Choose a day", systemImage: "calendar") { isChoosing = true }
        } label: {
            HStack(spacing: 8) {
                Text(day.title).font(font).lineLimit(1).minimumScaleFactor(0.6)
                Image(systemName: "chevron.down").font(.subheadline.weight(.bold))
            }
            .foregroundStyle(Color.primary).contentShape(.rect)
        }
        .accessibilityLabel(day.title).accessibilityHint("Chooses another day").accessibilityAddTraits(.isHeader)
        .sheet(isPresented: $isChoosing) {
            NavigationStack {
                DatePicker("Day", selection: Binding(get: { day.date }, set: { day = Day($0); isChoosing = false }), in: ...Day.today.date, displayedComponents: .date)
                    .datePickerStyle(.graphical).padding()
                    .navigationTitle("Choose a day").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { isChoosing = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

/// Seven rounded bars, one for each day through today.
struct WeekBars: View {
    let values: [Day: Double], goal: Double?, tint: Color
    var last = Day.today
    var height: CGFloat = 92
    /// The full height of a bar: the goal, or the highest day when that is more.
    nonisolated static func top(_ values: [Double], goal: Double?) -> Double { max(values.max() ?? 0, goal ?? 0) }
    var body: some View {
        let days = (0..<7).reversed().map { last.adding(-$0) }, top = Self.top(days.compactMap { values[$0] }, goal: goal)
        HStack(alignment: .bottom, spacing: 11) {
            ForEach(days) { day in
                VStack(spacing: 6) {
                    Capsule().fill(.track).frame(width: 14, height: height)
                        .overlay(alignment: .bottom) {
                            let share = GoalBar.share(values[day] ?? 0, of: top)
                            if share > 0 { Capsule().fill(tint).frame(height: max(height * share, 14)) }
                        }
                    Text(day.letter).font(.caption).dynamicTypeSize(...DynamicTypeSize.xLarge).fixedSize().frame(width: 14)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

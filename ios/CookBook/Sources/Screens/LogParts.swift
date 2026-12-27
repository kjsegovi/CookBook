import SwiftUI

/// The day's food as a filling bowl: protein at the bottom, then carbs, then fat.
struct BowlView: View {
    let amounts: Amounts, goal: Double?

    /// Each layer's share of the bowl, bottom first.
    static func layers(_ amounts: Amounts, goal: Double?) -> [(color: Color, share: Double)] {
        guard let calories = amounts[.calories], calories > 0 else { return [] }
        // Without a goal the bowl shows only the mix, always filled to the same height.
        let level = goal.map { min(calories / $0, 1) } ?? 0.7
        let energy: [(Color, Double)] = [(Color.accent, (amounts[.protein] ?? 0) * 4), (Color.grain, (amounts[.carbs] ?? 0) * 4), (Color.cream, (amounts[.fat] ?? 0) * 9)]
        let total = energy.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return [(Color.grain, level)] }
        return energy.map { (color: $0.0, share: $0.1 / total * level) }
    }

    var body: some View {
        let layers = Self.layers(amounts, goal: goal)
        VStack(spacing: 0) {
            Capsule().fill(.accent).frame(height: 6)
            HalfBowl().fill(.wash)
                .overlay {
                    GeometryReader { space in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            ForEach(layers.indices.reversed(), id: \.self) { index in
                                Rectangle().fill(layers[index].color).frame(height: space.size.height * layers[index].share)
                            }
                        }
                    }
                    .clipShape(HalfBowl())
                }
                .overlay { HalfBowl().stroke(.accent, lineWidth: 3) }
                .aspectRatio(1.9, contentMode: .fit)
                .padding(.horizontal, 8)
            Capsule().fill(.accent).frame(width: 64, height: 5).padding(.top, 3)
        }
        .accessibilityHidden(true)
    }
}
private struct HalfBowl: Shape {
    func path(in rect: CGRect) -> Path {
        // How far a quarter circle's control points sit from its ends.
        let bend: CGFloat = 0.5523, sideways: CGFloat = rect.width / 2 * bend, down: CGFloat = rect.minY + rect.height * bend
        let bottom = CGPoint(x: rect.midX, y: rect.maxY)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addCurve(to: bottom, control1: CGPoint(x: rect.maxX, y: down), control2: CGPoint(x: rect.midX + sideways, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.minY), control1: CGPoint(x: rect.midX - sideways, y: rect.maxY), control2: CGPoint(x: rect.minX, y: down))
        path.closeSubpath()
        return path
    }
}

/// A number typed by hand. The value follows every keystroke, so Save never misses the last digit.
struct NumberField: View {
    let label: String, unit: String
    @Binding var value: Double?
    @State private var text: String

    init(_ label: String, value: Binding<Double?>, unit: String = "") {
        self.label = label
        self.unit = unit
        _value = value
        _text = State(initialValue: Self.text(value.wrappedValue))
    }
    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField("None", text: $text)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .frame(minWidth: 60).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(unit.isEmpty ? label : "\(label), \(unit)")
                if !unit.isEmpty { Text(unit).foregroundStyle(.muted).accessibilityHidden(true) }
            }
        }
        .onChange(of: text) { _, new in value = Self.number(new) }
        .onChange(of: value) { _, new in if Self.number(text) != new { text = Self.text(new) } }
    }
    static func number(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let number = try? Double(text, format: .number), number.isFinite, number >= 0 else { return nil }
        return number
    }
    static func text(_ value: Double?) -> String { value.map { $0.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) } ?? "" }
}

/// Calories and the three macros in a row. Anything unknown says so.
struct AmountSummary: View {
    let amounts: Amounts
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top) { items }
            VStack(alignment: .leading, spacing: 8) { items }
        }
    }
    private var items: some View {
        ForEach([Nutrient.calories] + Nutrient.macros) { nutrient in
            VStack(alignment: .leading, spacing: 2) {
                Text(amounts[nutrient].map(nutrient.text) ?? "–").font(.heading(.title3))
                Text(nutrient.name).font(.footnote).foregroundStyle(.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(nutrient.name)
            .accessibilityValue(amounts[nutrient].map(nutrient.text) ?? "Not listed")
        }
    }
}

struct MealPicker: View {
    @Binding var meal: Meal
    var body: some View { Picker("Meal", selection: $meal) { ForEach(Meal.allCases) { Text($0.name).tag($0) } } }
}

/// Picks a day up to today.
struct DayPicker: View {
    @Binding var day: Day
    var body: some View {
        DatePicker("Day", selection: Binding(get: { day.date }, set: { day = Day($0) }), in: ...Day.today.date, displayedComponents: .date)
    }
}

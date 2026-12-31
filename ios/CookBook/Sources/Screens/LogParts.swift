import SwiftUI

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
    var body: some View { Picker("Meal", selection: $meal) { ForEach(Meal.allCases) { Text($0.title).tag($0) } } }
}

/// Picks a day up to today.
struct DayPicker: View {
    @Binding var day: Day
    var body: some View {
        DatePicker("Day", selection: Binding(get: { day.date }, set: { day = Day($0) }), in: ...Day.today.date, displayedComponents: .date)
    }
}

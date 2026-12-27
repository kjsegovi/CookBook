import SwiftUI

/// Food in the person's own words. Claude works out the numbers, and the person checks them before anything is logged.
struct DescribeFoodScreen: View {
    let day: Day
    @State var meal: Meal
    /// True when the person already asked, from the search results.
    let asksAtOnce: Bool
    let done: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var described: DescribedMeal
    @State private var hasStarted = false
    @State private var fixing: DescribedMeal.Item?
    @FocusState private var isWriting: Bool

    init(_ text: String, asksAtOnce: Bool, day: Day, meal: Meal, server: CookbookServer, done: @escaping () -> Void) {
        (self.day, self.asksAtOnce, self.done) = (day, asksAtOnce, done)
        _meal = State(initialValue: meal)
        _described = State(initialValue: DescribedMeal(text) { try await server.describeFood($0) })
    }

    var body: some View {
        List {
            if let problem = described.problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
            switch described.phase {
            case .writing: writing
            case .asking:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Claude is working it out…")
                    Text(described.words).font(.footnote).foregroundStyle(.muted).multilineTextAlignment(.center)
                    Text("This can take up to a minute.").font(.footnote).foregroundStyle(.muted)
                }
                .frame(maxWidth: .infinity).padding(.vertical).listRowBackground(Color.clear).accessibilityElement(children: .combine)
                Button("Cancel") { described.rewrite() }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            case .checking: checking
            }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle(described.phase == .checking ? "Check before you add" : "Describe your food")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $fixing) { item in
            DescribedAmountSheet(food: item.food) { count in
                if let index = described.items.firstIndex(where: { $0.id == item.id }) { described.items[index].food.count = count }
            }
        }
        .onAppear {
            guard !hasStarted else { return }
            hasStarted = true
            if asksAtOnce { described.start() } else { isWriting = true }
        }
        .onDisappear { if described.phase == .asking { described.rewrite() } }
    }

    @ViewBuilder private var writing: some View {
        Section {
            TextField("Two slices of pesto pizza from Trader Joe’s", text: $described.text, axis: .vertical).lineLimit(3...8).focused($isWriting)
        } footer: {
            Text("Say what you had and about how much. What you write here is sent to Claude, made by Anthropic, which may search the web for it. Nothing else from your log is sent.")
        }
        Button("Ask Claude") { isWriting = false; described.start() }.wideAction().disabled(!described.canAsk)
    }
    @ViewBuilder private var checking: some View {
        Section {
            ForEach(described.items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Button { fixing = item } label: { row(item.food) }.buttonStyle(.plain)
                    if let source = item.food.source { Link(destination: source.url) { Label(source.title, systemImage: "link").font(.footnote).lineLimit(1) }.buttonStyle(.borderless) }
                }
                .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { described.items.removeAll { $0.id == item.id } } }
            }
        } header: { Text("Tap one to change how much.") }
        Section {
            AmountSummary(amounts: described.total).padding(.vertical, 4)
            MealPicker(meal: $meal)
        } footer: { Text("Worked out by Claude, which can be wrong. Check it against the package if you have it.") }
        Button("Add to \(meal.rawValue)") {
            for food in described.entries(meal) { kitchen.diary.save(.food(food), on: day) }
            done()
        }
        .wideAction()
        .disabled(described.items.isEmpty)
        Button("Change the description") { described.rewrite() }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
    }
    private func row(_ food: DescribedFood) -> some View {
        let logged = food.logged(meal)
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(food.name)
                Text([food.brand.isEmpty ? nil : food.brand, logged.portionText].compactMap(\.self).joined(separator: ", ")).font(.footnote).foregroundStyle(.muted)
                if food.source == nil { Text("Estimate").font(.footnote).foregroundStyle(.muted) }
            }
            Spacer(minLength: 8)
            Text(logged.amounts[.calories].map(Nutrient.calories.text) ?? "Not known").fontWeight(.semibold)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens it to change how much")
    }
}

private struct DescribedAmountSheet: View {
    let food: DescribedFood, save: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var count: Double?

    init(food: DescribedFood, save: @escaping (Double) -> Void) {
        (self.food, self.save) = (food, save)
        _count = State(initialValue: food.count)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(food.name).font(.heading(.title2)).accessibilityAddTraits(.isHeader)
                    AmountSummary(amounts: food.amounts.scaled(by: count ?? 0)).padding(.vertical, 4)
                }
                Section { NumberField("How many", value: $count) } footer: { Text("Each one is \(food.portion).") }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("How much?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { if let count { save(count) }; dismiss() }.disabled((count ?? 0) <= 0 || (count ?? 0) > 50) }
            }
        }
    }
}

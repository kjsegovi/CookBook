import SwiftUI

/// The shared shopping list, by aisle.
struct GroceriesScreen: View {
    @Environment(Kitchen.self) private var kitchen
    /// Ticks on their way to the server.
    @State private var ticks: [String: Bool] = [:]
    @State private var new = ""
    @State private var problem: String?
    @State private var isBusy = false
    @State private var isPuttingAway = false

    private struct Tick: Encodable, Sendable { let id: String, checked: Bool }
    private struct NewItem: Encodable, Sendable { let name: String }
    private struct Purchase: Encodable, Sendable { let id: String, amount: Double?, unit: String, location: String }

    var body: some View {
        let items = kitchen.library.shopping.filter { !$0.addedToPantry }, groups = Dictionary(grouping: items) { $0.group.isEmpty ? "Other" : $0.group }
        let bought = items.filter(isChecked)
        NavigationStack {
            List {
                KitchenNotes(problem: problem)
                Section {
                    HStack {
                        TextField("Add an item", text: $new).submitLabel(.done).onSubmit(add)
                        if !new.trimmingCharacters(in: .whitespaces).isEmpty { Button("Add", action: add).buttonStyle(.borderless) }
                    }
                    Button("Add what the plan needs", systemImage: "calendar.badge.plus") { run("shopping.generate", ["week": Day.today.text]) }.disabled(isBusy)
                } footer: { Text("Looks at dinners for the next seven days, and leaves out what’s in your pantry.") }
                if items.isEmpty { Text("Nothing to buy.").foregroundStyle(.muted) }
                ForEach(groups.keys.sorted { ($0 == "Other" ? 1 : 0, $0) < ($1 == "Other" ? 1 : 0, $1) }, id: \.self) { group in
                    Section {
                        Text(group).font(.headline).accessibilityAddTraits(.isHeader).listRowSeparator(.hidden)
                        ForEach(groups[group] ?? []) { item in row(item) }
                    }
                }
                if !bought.isEmpty {
                    Button("Put ^[\(bought.count) bought item](inflect: true) in the pantry") { isPuttingAway = true }.wideAction().disabled(isBusy || !ticks.isEmpty)
                }
            }
            .scrollContentBackground(.hidden)
            .listSectionSpacing(12)
            .onSky()
            .navigationTitle("Groceries")
            .refreshable { await kitchen.refresh() }
            .confirmationDialog("Put these in the pantry?", isPresented: $isPuttingAway, titleVisibility: .visible) {
                Button("Put in the pantry") {
                    run("shopping.purchase", ["items": bought.map { Purchase(id: $0.id, amount: $0.amount, unit: $0.unit, location: Self.place(for: $0.group)) }])
                }
            } message: { Text("They leave this list, in the amounts shown. You can change them on the website.") }
        }
    }
    private func isChecked(_ item: ShoppingItem) -> Bool { ticks[item.id] ?? item.checked }
    /// Where a bought item goes, from its aisle.
    nonisolated static func place(for group: String) -> String {
        let group = group.lowercased()
        if group.contains("frozen") { return "Freezer" }
        return ["produce", "dairy", "meat", "seafood", "fish", "fridge", "deli"].contains { group.contains($0) } ? "Fridge" : "Pantry"
    }
    private func row(_ item: ShoppingItem) -> some View {
        let isChecked = isChecked(item)
        return Button { tick(item, !isChecked) } label: {
            HStack(spacing: 12) {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle").imageScale(.large).foregroundStyle(isChecked ? Color.accent : Color.muted)
                Text(item.name.prefix(1).uppercased() + item.name.dropFirst()).strikethrough(isChecked).foregroundStyle(isChecked ? Color.muted : Color.primary)
                Spacer(minLength: 8)
                if let amount = item.amount { Text(amount.formatted(.number.precision(.fractionLength(0...2))) + (item.unit.isEmpty ? "" : " " + item.unit)).foregroundStyle(.muted) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
        .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { run("shopping.delete", ["id": item.id]) } }
    }
    private func tick(_ item: ShoppingItem, _ checked: Bool) {
        guard ticks[item.id] == nil else { return }
        ticks[item.id] = checked
        Task {
            problem = await kitchen.change("shopping.toggle", Tick(id: item.id, checked: checked))
            ticks[item.id] = nil
        }
    }
    private func add() {
        let name = new.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isBusy else { return }
        isBusy = true
        Task {
            problem = await kitchen.change("shopping.save", NewItem(name: name))
            // What was typed stays when it couldn't be added.
            if problem == nil { new = "" }
            isBusy = false
        }
    }
    private func run(_ type: String, _ payload: some Encodable & Sendable) {
        isBusy = true
        Task { problem = await kitchen.change(type, payload); isBusy = false }
    }
}

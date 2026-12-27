import SwiftUI

/// What Claude may use, and everything it changed.
struct ClaudeScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @State private var undoing: ClaudeLink.Change?
    @State private var working: UUID?

    var body: some View {
        let claude = kitchen.claude, access = claude.access ?? ClaudeLink.Access()
        List {
            if let problem = claude.problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
            Section {
                choice("Our kitchen", "Recipes, week plan, pantry and shopping list, shared at home. Always on once it’s connected")
                Toggle(isOn: Binding(get: { access.health }, set: { set(health: $0, movement: access.movement) })) {
                    choice("My health log", "Food, drinks, exercise, weight and goals. Only yours")
                }
                if access.health {
                    Toggle(isOn: Binding(get: { access.movement }, set: { set(health: true, movement: $0) })) {
                        choice("Steps and workouts", "Copied from Apple Health on this iPhone: the last \(ClaudeLink.days) days, with each workout’s start time, distance and heart rate, and a run’s splits")
                    }
                    if claude.canAskForHeartRate { Button("Allow heart rate", systemImage: "heart") { Task { await claude.askForHeartRate() } } }
                }
            } header: { Text("What Claude can use") } footer: {
                Text("This works after you connect CookBook in Claude. Turning something off stops it right away. Turning off steps and workouts also deletes the copy.")
            }
            .disabled(claude.access == nil || claude.isBusy)
            Section {
                if claude.changes.isEmpty { Text("Nothing in the last 30 days.").foregroundStyle(.muted) }
                ForEach(claude.changes) { change in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(change.summary).foregroundStyle(change.undone ? .muted : .primary)
                            Text(detail(change)).font(.footnote).foregroundStyle(.muted)
                        }
                        Spacer(minLength: 8)
                        if working == change.id { ProgressView() }
                        else if !change.undone { Button("Undo") { undoing = change }.buttonStyle(.borderless).disabled(working != nil).accessibilityLabel("Undo: \(change.summary)") }
                    }
                }
            } header: { Text("What Claude changed") } footer: { Text("You can undo a change for 30 days, unless the same thing was changed again since.") }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Claude")
        .navigationBarTitleDisplayMode(.inline)
        .task { await claude.load() }
        .refreshable { await claude.load() }
        .confirmationDialog("Undo this change?", isPresented: Binding(get: { undoing != nil }, set: { if !$0 { undoing = nil } }), titleVisibility: .visible, presenting: undoing) { change in
            Button("Undo") { undo(change) }
        } message: { change in Text(change.area == .home ? "\(change.summary). This changes it back for everyone at home." : "\(change.summary).") }
    }
    private func choice(_ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
            Text(detail).font(.footnote).foregroundStyle(.muted)
        }
    }
    private func detail(_ change: ClaudeLink.Change) -> String {
        [change.at.formatted(.relative(presentation: .named)), change.area == .health ? "only you see this" : change.mine ? nil : "asked by someone else at home", change.undone ? "undone" : nil].compactMap(\.self).joined(separator: ", ")
    }
    private func set(health: Bool, movement: Bool) { Task { await kitchen.claude.choose(.init(health: health, movement: movement)) } }
    private func undo(_ change: ClaudeLink.Change) {
        working = change.id
        Task {
            if await kitchen.claude.undo(change) {
                if change.area == .home { await kitchen.refresh() } else { await kitchen.diary.sync() }
            }
            working = nil
        }
    }
}

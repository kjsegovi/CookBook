import BackgroundTasks
import EventKit
import SwiftUI

private let refreshTask = "com.kjsegovi.cookbook.trial.refresh"

@main
struct TrialApp: App {
    @StateObject private var list = TestList()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup { TrialView(list: list, log: list.log) }
            .onChange(of: phase) { _, now in
                if now == .active { Task { await list.refresh(reason: "app opened") } }
                if now == .background { Task { await scheduleRefresh() } }
            }
            .backgroundTask(.appRefresh(refreshTask)) {
                await scheduleRefresh()
                await list.refresh(reason: "background refresh")
            }
    }

    /// Asks for a refresh no sooner than 15 minutes from now. iOS decides when, or whether, it runs.
    @MainActor private func scheduleRefresh() async {
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        do { try await BGTaskScheduler.shared.submitTaskRequest(request) }
        catch { list.log.add("Background refresh unavailable: \(error.localizedDescription)") }
    }
}

struct TrialView: View {
    @ObservedObject var list: TestList
    @ObservedObject var log: TrialLog

    var body: some View {
        NavigationStack {
            List {
                if list.access != .fullAccess { accessSection }
                else if !list.listFound { missingListSection }
                else { groceries }
                Section("What happened") {
                    LabeledContent("Background refreshes", value: "\(log.backgroundRuns)")
                    ForEach(log.entries) { entry in
                        VStack(alignment: .leading) {
                            Text(entry.text)
                            Text(entry.at, format: .dateTime.month().day().hour().minute().second())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(TestList.name)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Add samples", systemImage: "plus") { Task { await list.addSamples() } }
                    Button("Remove samples", systemImage: "trash") { Task { await list.removeSamples() } }
                }
            }
            .refreshable { await list.refresh(reason: "pulled to refresh") }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: list.storeObject).receive(on: RunLoop.main)) { _ in
            Task { await list.refresh(reason: "Reminders reported a change") }
        }
        .alert("Reminders Trial", isPresented: Binding(get: { list.message != nil }, set: { if !$0 { list.message = nil } })) {
            Button("OK") {}
        } message: { Text(list.message ?? "") }
    }

    private var groceries: some View {
        Section("Groceries") {
            if list.items.isEmpty { Text("The list is empty. Add samples to start.").foregroundStyle(.secondary) }
            ForEach(list.items) { item in
                Button { Task { await list.setDone(item, !item.done) } } label: {
                    Label(item.title, systemImage: item.done ? "checkmark.circle.fill" : "circle")
                        .strikethrough(item.done)
                }
                .accessibilityAddTraits(item.done ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var accessSection: some View {
        Section {
            if list.access == .notDetermined {
                Text("This trial needs Reminders access. It only uses the list named “\(TestList.name)”.")
                Button("Allow Reminders") { Task { await list.requestAccess() } }
            } else {
                Text("Reminders access is off. Turn it on in Settings → Apps → Reminders Trial.")
            }
        }
    }

    private var missingListSection: some View {
        Section {
            Text("Make a list named “\(TestList.name)” in Reminders, choose the Groceries type, and share it.")
            Button("Make a plain test list instead") { Task { await list.createList() } }
        }
    }
}

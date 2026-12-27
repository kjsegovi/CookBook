import Charts
import SwiftUI

/// Two tiles on Today that open the Movement screen.
struct MovementSection: View {
    let day: Day
    @Environment(Kitchen.self) private var kitchen

    var body: some View {
        let movement = kitchen.movement(on: day)
        Section("Movement") {
            NavigationLink { MovementScreen(day: day) } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { tiles(movement) }
                    VStack(alignment: .leading, spacing: 12) { tiles(movement) }
                }
                .padding(.vertical, 4)
            }
        }
    }
    @ViewBuilder private func tiles(_ movement: DayMovement) -> some View {
        MovementTile(symbol: "shoeprints.fill", value: movement.steps?.wholeText ?? "–", name: "steps", missing: kitchen.health.isOn(.steps) ? "No steps found" : "Steps aren’t connected")
        MovementTile(symbol: "stopwatch", value: "\(movement.minutes.wholeText) min", name: "exercise", missing: nil)
    }
}
private struct MovementTile: View {
    let symbol: String, value: String, name: String, missing: String?
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.move).frame(width: 34, height: 34).background(.moveWash, in: .rect(cornerRadius: 10)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.headline).foregroundStyle(.move)
                Text(name).font(.footnote).foregroundStyle(.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value == "–" ? missing ?? name : "\(value) \(name)")
    }
}

extension Double {
    var wholeText: String { formatted(.number.precision(.fractionLength(0))) }
}

struct MovementScreen: View {
    let day: Day
    @Environment(Kitchen.self) private var kitchen
    @State private var isAdding = false
    @State private var isConnecting = false
    @State private var editing: LogEntry?

    var body: some View {
        let movement = kitchen.movement(on: day), goals = kitchen.diary.log.goals.values
        let entries = kitchen.diary.entries(on: day).filter { $0.exercise != nil }, workouts = kitchen.health.workouts(on: day)
        List {
            Section {
                if let steps = movement.steps {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(steps.wholeText).font(.heading(.largeTitle)).foregroundStyle(.move)
                            Text(day == .today ? "steps so far" : "steps").foregroundStyle(.muted)
                        }
                        .accessibilityElement(children: .combine)
                        StepChart(steps: kitchen.health.steps, last: day, goal: goals.steps)
                    }
                    .padding(.vertical, 4)
                } else if kitchen.health.isOn(.steps) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No steps found").font(.headline)
                        Text("If you expected some, open the Health app, tap your picture, then Apps, then HealthyTracking, and check that Steps is on.").font(.callout).foregroundStyle(.muted)
                    }
                }
                Button(kitchen.health.isOn(.steps) ? "Apple Health settings" : "Connect Apple Health", systemImage: "heart") { isConnecting = true }
            } footer: { Text("Steps and workouts come from Apple Health, with your permission. " + (kitchen.claude.access?.movement == true ? "They’re copied to your account while you let Claude see them." : "They stay on this phone and your watch.")) }

            Section(day == .today ? "Exercise today" : "Exercise") {
                ForEach(workouts) { workout in
                    ExerciseRow(name: workout.name, minutes: workout.minutes, details: [workout.start.formatted(date: .omitted, time: .shortened), workout.meters.map(Units().distanceText), workout.calories.map(Self.calories), "Apple Health"])
                }
                ForEach(entries) { entry in
                    if let exercise = entry.exercise {
                        Button { editing = entry } label: {
                            ExerciseRow(name: exercise.name, minutes: exercise.minutes, details: [entry.loggedAt.formatted(date: .omitted, time: .shortened), exercise.calories.map(Self.calories)])
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens it to change or remove")
                        .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { kitchen.diary.remove(entry) } }
                    }
                }
                Button("Add exercise", systemImage: "plus") { isAdding = true }
            }
            Section {
                Toggle("Count exercise toward food", isOn: Binding(get: { goals.countsExercise }, set: { on in
                    var goals = goals
                    goals.countsExercise = on
                    kitchen.diary.save(goals)
                }))
            } footer: { Text(goals.countsExercise ? "The calories you burn are added to that day’s food goal." : "Off, so a workout doesn’t change your food goal.") }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Movement")
        .refreshable { await kitchen.health.refresh() }
        .sheet(isPresented: $isAdding) { ExerciseSheet(day: day) }
        .sheet(isPresented: $isConnecting) { NavigationStack { AppleHealthScreen(isSheet: true) } }
        .sheet(item: $editing) { EntryEditor(entry: $0) }
    }
    private static func calories(_ calories: Double) -> String { "about \(calories.wholeText) calories" }
}

private struct ExerciseRow: View {
    let name: String, minutes: Double, details: [String?]
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(details.compactMap(\.self).joined(separator: ", ")).font(.footnote).foregroundStyle(.muted)
            }
            Spacer(minLength: 8)
            Text(minutes.minutesText).fontWeight(.semibold)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct StepChart: View {
    let steps: [Day: Double], last: Day, goal: Double?
    var body: some View {
        let days = (0..<7).reversed().map { last.adding(-$0) }
        Chart {
            ForEach(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Steps", steps[day] ?? 0), width: .ratio(0.6))
                    .foregroundStyle(day == last ? Color.move : Color.move.opacity(0.4)).cornerRadius(4)
            }
            if let goal {
                RuleMark(y: .value("Goal", goal)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.muted)
                    .annotation(position: .top, alignment: .trailing) { Text("Your goal, \(goal.wholeText)").font(.caption).foregroundStyle(.muted) }
            }
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day)) { AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) } }
        .frame(height: 180)
    }
}

struct ExerciseSheet: View {
    @State var day: Day
    /// Set when changing something already logged.
    var entry: LogEntry?
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var activity = Activity.all[0]
    @State private var minutes = 45.0
    @State private var effort = LoggedExercise.Effort.medium
    @State private var start = Date.now
    /// Typed in place of the estimate.
    @State private var typed: Double?
    @State private var isFixing = false

    init(day: Day, entry: LogEntry? = nil) {
        _day = State(initialValue: day)
        self.entry = entry
        if let exercise = entry?.exercise {
            _activity = State(initialValue: Activity.named(exercise.name) ?? Activity(name: exercise.name, symbol: "figure.mixed.cardio", cost: Activity.all.last!.cost))
            _minutes = State(initialValue: exercise.minutes)
            _effort = State(initialValue: exercise.effort ?? .medium)
            _start = State(initialValue: exercise.loggedAt ?? day.date)
            _typed = State(initialValue: exercise.calories)
            _isFixing = State(initialValue: exercise.calories != nil)
        } else {
            _start = State(initialValue: (day == .today ? Date.now : day.date).addingTimeInterval(-45 * 60))
        }
    }
    private var weight: Double? { kitchen.weights.last?.kilograms }
    private var estimate: Double { activity.calories(minutes: minutes, effort: effort, kilograms: weight ?? 70) }
    private var shown: [Activity] {
        let words = search.trimmingCharacters(in: .whitespaces)
        if !words.isEmpty { return Activity.all.filter { $0.name.localizedStandardContains(words) } }
        return Activity.common.contains(activity) ? Activity.common : [activity] + Activity.common.prefix(5)
    }

    var body: some View {
        LogSheet(title: entry == nil ? "Add exercise" : "Change exercise") {
            Section {
                TextField("Search activities", text: $search).autocorrectionDisabled()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(shown) { choice in
                        Button { activity = choice; search = "" } label: {
                            VStack(spacing: 6) {
                                Image(systemName: choice.symbol).font(.title3)
                                Text(choice.name).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                            }
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 68)
                            .foregroundStyle(choice == activity ? Color.white : .move)
                            .background(choice == activity ? Color(red: 0.55, green: 0.247, blue: 0.369) : .moveWash, in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityAddTraits(choice == activity ? .isSelected : [])
                    }
                }
                if shown.isEmpty { Text("No match. Choose Other for anything not listed.").foregroundStyle(.muted) }
            }
            Section {
                Stepper(value: $minutes, in: 5...1440, step: 5) { LabeledContent("How long?", value: minutes.minutesText) }
                Picker("Effort", selection: $effort) { ForEach(LoggedExercise.Effort.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                DatePicker("Started", selection: $start, in: ...Date.now)
            }
            Section {
                if isFixing { NumberField("Calories", value: $typed) }
                else {
                    LabeledContent("About \(estimate.wholeText) calories") { Button("Fix it") { typed = estimate; isFixing = true }.buttonStyle(.borderless) }
                }
                if isFixing { Button("Use the estimate, \(estimate.wholeText)") { isFixing = false; typed = nil } }
            } footer: { Text(weight == nil ? "A typical estimate. Add your weight for a closer one." : "Estimated from your latest weight, the time and the effort.") }
            let already = kitchen.health.workouts(on: Day(start))
            if !already.isEmpty {
                Section {
                    ForEach(already) { Text("\($0.name), \($0.minutes.minutesText), \($0.start.formatted(date: .omitted, time: .shortened))") }
                } header: { Text("Already here from Apple Health") } footer: { Text("So you don’t add the same workout twice.") }
            }
            Button(entry == nil ? "Add \(activity.name.lowercased())" : "Save", action: save).wideAction()
            if let entry { Section { RemoveButton(entry: entry) } }
        }
    }
    private func save() {
        let exercise = LoggedExercise(name: activity.name, minutes: minutes, calories: isFixing ? typed : estimate, effort: effort, loggedAt: start)
        kitchen.diary.save(.exercise(exercise), on: Day(start), replacing: entry)
        dismiss()
    }
}

struct AppleHealthScreen: View {
    var isSheet = false
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var asking: [HealthKind] = []

    var body: some View {
        let health = kitchen.health
        List {
            if !health.isAvailable { Text("Apple Health isn’t available on this device.").foregroundStyle(.muted) }
            if let problem = health.problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
            if HealthKind.allCases.allSatisfy({ !health.isOn($0) }) {
                Section {
                    Button("Turn on the usual ones", systemImage: "heart") { turn(HealthKind.usual, on: true) }
                } footer: { Text("Everything below except sending your weight. Apple asks you once, and you choose what to allow. Or pick them one by one.") }
            }
            Section("Comes in") { ForEach(HealthKind.comingIn) { row($0) } }
            Section { ForEach(HealthKind.goingOut) { row($0) } } header: { Text("Goes out") } footer: {
                Text("Sending starts with the day you turn it on. What the app adds is marked as its own, so it never comes back in and counts twice. If you fix or remove a meal here, it’s fixed in Apple Health too.")
            }
            Section {
                Text(kitchen.claude.access?.movement == true ? "What comes in from Apple Health stays on this phone, except steps and workouts with their heart rate, because you let Claude see them. You can turn that off in Goals and privacy, under Claude." : "What comes in from Apple Health stays on this phone. It isn’t sent to your account or anyone else.").font(.callout)
                Text("To see or change what you allowed, open the Health app, tap your picture, then Apps, then HealthyTracking.").font(.callout).foregroundStyle(.muted)
            }
        }
        .disabled(!health.isAvailable)
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if isSheet { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } } }
    }
    private func row(_ kind: HealthKind) -> some View {
        Toggle(isOn: Binding(get: { asking.contains(kind) || kitchen.health.isOn(kind) }, set: { turn([kind], on: $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.name)
                Text(kind.detail).font(.footnote).foregroundStyle(.muted)
            }
        }
        .disabled(!asking.isEmpty)
    }
    private func turn(_ kinds: [HealthKind], on: Bool) {
        if on { asking = kinds }
        Task {
            await kitchen.health.turn(kinds, on: on, log: kitchen.diary.log)
            asking = []
        }
    }
}

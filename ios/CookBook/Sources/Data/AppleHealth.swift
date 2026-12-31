import Foundation
import HealthKit

/// Reads and writes Apple Health on this phone. Each saved thing carries its log entry's id, so it can be found again.
struct AppleHealth: HealthStore {
    private let store = HKHealthStore()
    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func ask(for kinds: [HealthKind]) async throws {
        var read: Set<HKObjectType> = [], write: Set<HKSampleType> = []
        for kind in kinds {
            switch kind {
            case .steps: read.insert(HKQuantityType(.stepCount))
            case .workouts: read.formUnion([HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming)])
            case .weightIn: read.insert(HKQuantityType(.bodyMass))
            case .food: write.formUnion(Self.nutrients.map { HKQuantityType($0.type) })
            case .drinks: write.formUnion(Self.drinkTypes)
            case .exercise: write.formUnion([HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned)])
            case .weightOut: write.insert(HKQuantityType(.bodyMass))
            }
        }
        try await store.requestAuthorization(toShare: write, read: read)
    }

    // Reading ----------------------------------------------------------------
    func steps(from first: Day) async throws -> [Day: Double] {
        let start = Calendar.current.startOfDay(for: first.date)
        let query = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: HKQuery.predicateForSamples(withStart: start, end: nil)),
                                                          options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        var days: [Day: Double] = [:]
        try await query.result(for: store).enumerateStatistics(from: start, to: .now) { day, _ in
            if let sum = day.sumQuantity() { days[Day(day.startDate)] = sum.doubleValue(for: .count()) }
        }
        return days
    }
    func workouts(from first: Day) async throws -> [HealthWorkout] {
        let query = HKSampleQueryDescriptor(predicates: [.workout(others(from: first))], sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).map { workout in
            let distance = [HKQuantityTypeIdentifier.distanceWalkingRunning, .distanceCycling, .distanceSwimming].compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }.first
            return HealthWorkout(id: workout.uuid, name: Self.name(workout.workoutActivityType), start: workout.startDate, minutes: workout.duration / 60,
                                 calories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()), meters: distance)
        }
    }
    func details(of workout: HealthWorkout, splitEvery length: Double) async throws -> WorkoutDetails {
        let find = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObject(with: workout.id))], sortDescriptors: [], limit: 1)
        guard let saved = try await find.result(for: store).first else { return WorkoutDetails() }
        let beats = try await beats(from: saved.startDate, to: saved.endDate), rate = HKUnit.count().unitDivided(by: .minute())
        let heart = saved.statistics(for: HKQuantityType(.heartRate)), elapsed = saved.endDate.timeIntervalSince(saved.startDate)
        var details = WorkoutDetails(elapsedMinutes: elapsed / 60)
        // A workout carries its own heart rate summary, even when heart rate wasn't allowed. Without beats to read, it stays out.
        if !beats.isEmpty {
            details.averageHeartRate = heart?.averageQuantity()?.doubleValue(for: rate) ?? WorkoutDetails.average(beats)
            details.maxHeartRate = heart?.maximumQuantity()?.doubleValue(for: rate) ?? beats.map(\.rate).max()
        }
        guard saved.workoutActivityType == .running, let total = workout.meters else { return details }
        let pieces = HKQuantitySeriesSampleQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.distanceWalkingRunning), predicate: HKQuery.predicateForObjects(from: saved)), options: .orderByQuantitySampleStartDate)
        var stretches: [WorkoutDetails.Stretch] = []
        for try await piece in pieces.results(for: store) { stretches.append(.init(time: piece.dateInterval, meters: piece.quantity.doubleValue(for: .meter()))) }
        let pauses = WorkoutDetails.pauses(manual: Self.pauses(in: saved, .pause, .resume), automatic: Self.pauses(in: saved, .motionPaused, .motionResumed), elapsed: elapsed, active: saved.duration)
        details.splits = WorkoutDetails.splits(from: saved.startDate, stretches: stretches, total: total, beats: beats, pauses: pauses, every: length)
        return details
    }
    /// Empty when heart rate was refused, which Apple doesn't tell, or never asked for.
    private func beats(from start: Date, to end: Date) async throws -> [WorkoutDetails.Beat] {
        let query = HKQuantitySeriesSampleQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: start, end: end)), options: .orderByQuantitySampleStartDate)
        var beats: [WorkoutDetails.Beat] = []
        do { for try await beat in query.results(for: store) { beats.append(.init(date: beat.dateInterval.start, rate: beat.quantity.doubleValue(for: .count().unitDivided(by: .minute())))) } }
        catch let error as HKError where error.code == .errorAuthorizationNotDetermined { return [] }
        return beats
    }
    private static func pauses(in workout: HKWorkout, _ stop: HKWorkoutEventType, _ go: HKWorkoutEventType) -> [DateInterval] {
        var pauses: [DateInterval] = [], since: Date?
        for event in (workout.workoutEvents ?? []).sorted(by: { $0.dateInterval.start < $1.dateInterval.start }) {
            if event.type == stop { since = since ?? event.dateInterval.start }
            else if event.type == go, let start = since { pauses.append(DateInterval(start: start, end: event.dateInterval.start)); since = nil }
        }
        if let since, since < workout.endDate { pauses.append(DateInterval(start: since, end: workout.endDate)) }
        return pauses
    }
    func heartRateIsUnasked() async -> Bool { (try? await store.statusForAuthorizationRequest(toShare: [], read: [HKQuantityType(.heartRate)])) == .shouldRequest }
    func askForHeartRate() async throws { try await store.requestAuthorization(toShare: [], read: [HKQuantityType(.heartRate)]) }
    func weights(from first: Day) async throws -> [HealthWeight] {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: others(from: first))], sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).map { HealthWeight(date: $0.startDate, kilograms: $0.quantity.doubleValue(for: .gramUnit(with: .kilo))) }
    }
    /// Everything from this day on that this app didn't save itself.
    private func others(from first: Day) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: Calendar.current.startOfDay(for: first.date), end: nil),
            NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: HKSource.default())),
        ])
    }

    // Writing ----------------------------------------------------------------
    func save(_ entry: LogEntry) async throws {
        let date = Self.time(of: entry)
        // The same identifier replaces an earlier copy, in case what was sent has been forgotten.
        func metadata(_ part: String, _ name: String?) -> [String: Any] {
            var metadata: [String: Any] = [HKMetadataKeyExternalUUID: entry.id.uuidString, HKMetadataKeySyncIdentifier: entry.id.uuidString + "-" + part,
                                           HKMetadataKeySyncVersion: Int(entry.changedAt.timeIntervalSince1970 * 1000)]
            if let name { metadata[HKMetadataKeyFoodType] = name }
            return metadata
        }
        func sample(_ type: HKQuantityTypeIdentifier, _ amount: Double, _ unit: HKUnit, _ name: String?) -> HKQuantitySample {
            HKQuantitySample(type: HKQuantityType(type), quantity: HKQuantity(unit: unit, doubleValue: amount), start: date, end: date, metadata: metadata(type.rawValue, name))
        }
        func allowed(_ samples: [HKQuantitySample]) -> [HKQuantitySample] { samples.filter { store.authorizationStatus(for: $0.quantityType) == .sharingAuthorized } }

        let samples: [HKQuantitySample]
        switch entry.details {
        case .food(let food): samples = Self.nutrients.compactMap { nutrient in food.amounts[nutrient.nutrient].map { sample(nutrient.type, $0, nutrient.unit, food.name) } }
        case .drink(let drink):
            samples = Self.nutrients.compactMap { nutrient in
                guard Self.drinkTypes.contains(HKQuantityType(nutrient.type)), let amount = drink.amounts[nutrient.nutrient], amount > 0 else { return nil }
                return sample(nutrient.type, amount, nutrient.unit, drink.name)
            } + (drink.countsAsWater ? [sample(.dietaryWater, drink.milliliters, .literUnit(with: .milli), drink.name)] : [])
              + (drink.amounts[.alcohol].map { $0 > 0 ? [sample(.numberOfAlcoholicBeverages, $0 / 14, .count(), drink.name)] : [] } ?? [])
        case .weight(let weight): samples = [sample(.bodyMass, weight.kilograms, .gramUnit(with: .kilo), nil)]
        case .exercise(let exercise): return try await save(exercise, start: date, metadata: metadata("workout", nil))
        }
        guard !samples.isEmpty else { return }
        // Someone may allow calories and refuse a vitamin. Only refusing everything is a problem.
        let permitted = allowed(samples)
        guard !permitted.isEmpty else { throw HKError(.errorAuthorizationDenied) }
        try await store.save(permitted)
    }
    private func save(_ exercise: LoggedExercise, start: Date, metadata: [String: Any]) async throws {
        let settings = HKWorkoutConfiguration(), end = start.addingTimeInterval(exercise.minutes * 60)
        settings.activityType = Self.type(exercise.name)
        let builder = HKWorkoutBuilder(healthStore: store, configuration: settings, device: nil)
        try await builder.beginCollection(at: start)
        if let calories = exercise.calories, calories > 0, store.authorizationStatus(for: HKQuantityType(.activeEnergyBurned)) == .sharingAuthorized {
            let energy = HKQuantitySample(type: HKQuantityType(.activeEnergyBurned), quantity: HKQuantity(unit: .kilocalorie(), doubleValue: calories), start: start, end: end,
                                          metadata: [HKMetadataKeyExternalUUID: metadata[HKMetadataKeyExternalUUID] ?? ""])
            try await builder.addSamples([energy])
        }
        try await builder.addMetadata(metadata)
        try await builder.endCollection(at: end)
        _ = try await builder.finishWorkout()
    }
    func remove(_ id: UUID) async throws {
        let mine = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id.uuidString])
        let types = Set(Self.nutrients.map { HKQuantityType($0.type) as HKSampleType }).union(Self.drinkTypes).union([HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned), HKQuantityType(.bodyMass)])
        for type in types where store.authorizationStatus(for: type) == .sharingAuthorized { _ = try await store.deleteObjects(of: type, predicate: mine) }
    }

    /// An entry added later for another day keeps its day: noon, when its time says something else.
    static func time(of entry: LogEntry) -> Date { min(Day(entry.loggedAt) == entry.day ? entry.loggedAt : entry.day.date, .now) }

    // Names ------------------------------------------------------------------
    static let nutrients: [(nutrient: Nutrient, type: HKQuantityTypeIdentifier, unit: HKUnit)] = {
        let g = HKUnit.gram(), mg = HKUnit.gramUnit(with: .milli), mcg = HKUnit.gramUnit(with: .micro)
        return [
            (.calories, .dietaryEnergyConsumed, .kilocalorie()), (.protein, .dietaryProtein, g), (.carbs, .dietaryCarbohydrates, g), (.fat, .dietaryFatTotal, g),
            (.fiber, .dietaryFiber, g), (.sugar, .dietarySugar, g), (.saturatedFat, .dietaryFatSaturated, g), (.monounsaturatedFat, .dietaryFatMonounsaturated, g),
            (.polyunsaturatedFat, .dietaryFatPolyunsaturated, g), (.cholesterol, .dietaryCholesterol, mg), (.sodium, .dietarySodium, mg), (.potassium, .dietaryPotassium, mg),
            (.calcium, .dietaryCalcium, mg), (.iron, .dietaryIron, mg), (.magnesium, .dietaryMagnesium, mg), (.phosphorus, .dietaryPhosphorus, mg), (.zinc, .dietaryZinc, mg),
            (.copper, .dietaryCopper, mg), (.manganese, .dietaryManganese, mg), (.selenium, .dietarySelenium, mcg), (.vitaminA, .dietaryVitaminA, mcg), (.vitaminC, .dietaryVitaminC, mg),
            (.vitaminD, .dietaryVitaminD, mcg), (.vitaminE, .dietaryVitaminE, mg), (.vitaminK, .dietaryVitaminK, mcg), (.thiamin, .dietaryThiamin, mg), (.riboflavin, .dietaryRiboflavin, mg),
            (.niacin, .dietaryNiacin, mg), (.vitaminB6, .dietaryVitaminB6, mg), (.folate, .dietaryFolate, mcg), (.vitaminB12, .dietaryVitaminB12, mcg), (.caffeine, .dietaryCaffeine, mg),
        ]
    }()
    private static let drinkTypes: Set<HKSampleType> = [HKQuantityType(.dietaryWater), HKQuantityType(.dietaryCaffeine), HKQuantityType(.numberOfAlcoholicBeverages), HKQuantityType(.dietaryEnergyConsumed),
                                                        HKQuantityType(.dietaryProtein), HKQuantityType(.dietaryCarbohydrates), HKQuantityType(.dietaryFatTotal), HKQuantityType(.dietarySugar)]
    private static let types: [(name: String, type: HKWorkoutActivityType)] = [
        ("Strength training", .traditionalStrengthTraining), ("Yoga", .yoga), ("Swim", .swimming), ("Cycling", .cycling), ("Walk", .walking), ("Hike", .hiking), ("Run", .running),
        ("Rowing", .rowing), ("Elliptical", .elliptical), ("Stairs", .stairClimbing), ("Interval training", .highIntensityIntervalTraining), ("Pilates", .pilates), ("Dance", .cardioDance),
        ("Tennis", .tennis), ("Basketball", .basketball), ("Soccer", .soccer), ("Skiing", .downhillSkiing), ("Climbing", .climbing), ("Golf", .golf), ("Strength training", .functionalStrengthTraining),
        ("Core training", .coreTraining), ("Mixed cardio", .mixedCardio), ("Cooldown", .cooldown), ("Pickleball", .pickleball), ("Snowboarding", .snowboarding), ("Stairs", .stairs), ("Tai chi", .taiChi),
    ]
    static func type(_ name: String) -> HKWorkoutActivityType { types.first { $0.name == name }?.type ?? .other }
    static func name(_ type: HKWorkoutActivityType) -> String { types.first { $0.type == type }?.name ?? "Workout" }
}

import Foundation
import HealthKit

/// Today's steps, straight from Apple Health on this device. Nil when it is locked or hasn't been allowed.
enum StepCount {
    static func today() async -> Double? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let start = Calendar.current.startOfDay(for: .now)
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: HKQuery.predicateForSamples(withStart: start, end: nil)), options: .cumulativeSum)
        return (try? await query.result(for: HKHealthStore()))?.sumQuantity()?.doubleValue(for: .count())
    }
}

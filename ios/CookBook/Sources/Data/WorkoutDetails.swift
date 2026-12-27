import Foundation

/// What a workout holds beyond its totals. Read only for workouts the person shares with Claude.
struct WorkoutDetails: Equatable, Sendable {
    struct Split: Equatable, Sendable {
        /// Without pauses, like the workout's own time.
        let seconds: Double, averageHeartRate: Double?
        /// Set on a last split shorter than the others.
        let meters: Double?
    }
    /// From start to end with any pauses, the way a race is timed.
    var elapsedMinutes: Double?
    var averageHeartRate: Double?, maxHeartRate: Double?
    var splits: [Split] = []

    struct Stretch: Sendable { let time: DateInterval, meters: Double }
    struct Beat: Sendable { let date: Date, rate: Double }

    /// Cuts a run into equal lengths. Empty when the distance pieces don't add up to the run's distance, because then the splits would be wrong.
    static func splits(from start: Date, stretches: [Stretch], total: Double, beats: [Beat], pauses: [DateInterval], every length: Double) -> [Split] {
        let sum = stretches.map(\.meters).reduce(0, +)
        guard length > 0, sum > 0, abs(sum - total) <= total * 0.03 + 50 else { return [] }
        var splits: [Split] = [], covered = 0.0, from = start, last = start
        func close(at end: Date, meters: Double?) {
            let time = DateInterval(start: from, end: max(from, end))
            let paused = pauses.compactMap { $0.intersection(with: time)?.duration }.reduce(0, +)
            splits.append(Split(seconds: time.duration - paused, averageHeartRate: average(beats.filter { $0.date >= time.start && $0.date < time.end }), meters: meters))
            from = time.end
        }
        for stretch in stretches.sorted(by: { $0.time.start < $1.time.start }) where stretch.meters > 0 {
            var used = 0.0
            while covered + stretch.meters - used >= length {
                used += length - covered
                close(at: stretch.time.start.addingTimeInterval(stretch.time.duration * used / stretch.meters), meters: nil)
                covered = 0
            }
            covered += stretch.meters - used
            last = max(last, stretch.time.end)
        }
        // A few steps past the last full one aren't a split.
        if covered >= 50 { close(at: last, meters: covered) }
        return splits
    }
    static func average(_ beats: [Beat]) -> Double? { beats.isEmpty ? nil : beats.map(\.rate).reduce(0, +) / Double(beats.count) }

    /// The pauses that explain the workout's time. Automatic ones count only when that time leaves them out.
    static func pauses(manual: [DateInterval], automatic: [DateInterval], elapsed: Double, active: Double) -> [DateInterval] {
        let paused = elapsed - active, all = joined(manual + automatic), manual = joined(manual)
        func miss(_ pauses: [DateInterval]) -> Double { abs(pauses.map(\.duration).reduce(0, +) - paused) }
        return miss(all) < miss(manual) ? all : manual
    }
    private static func joined(_ pauses: [DateInterval]) -> [DateInterval] {
        pauses.sorted { $0.start < $1.start }.reduce(into: []) { joined, next in
            if let last = joined.last, next.start <= last.end { joined[joined.count - 1] = DateInterval(start: last.start, end: max(last.end, next.end)) } else { joined.append(next) }
        }
    }
}

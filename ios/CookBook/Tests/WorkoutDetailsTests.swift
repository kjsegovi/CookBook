import Foundation
import Testing
@testable import CookBook

struct WorkoutDetailsTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func time(_ from: Double, _ to: Double) -> DateInterval { DateInterval(start: start.addingTimeInterval(from), end: start.addingTimeInterval(to)) }
    /// 5 meters every 2 seconds.
    private func steady(_ meters: Double) -> [WorkoutDetails.Stretch] { (0..<Int(meters / 5)).map { .init(time: time(Double($0) * 2, Double($0) * 2 + 2), meters: 5) } }

    @Test func aRunIsCutIntoEqualLengthsAndARest() {
        let beats = (0..<100).map { WorkoutDetails.Beat(date: start.addingTimeInterval(Double($0) * 10), rate: $0 < 40 ? 140 : 160) }
        let splits = WorkoutDetails.splits(from: start, stretches: steady(2300).shuffled(), total: 2300, beats: beats, pauses: [], every: 1000)
        #expect(splits.map { $0.seconds.rounded() } == [400, 400, 120])
        #expect(splits.map(\.averageHeartRate) == [140, 160, 160])
        #expect(splits.map { $0.meters?.rounded() } == [nil, nil, 300])
    }
    @Test func onePieceCanHoldSeveralSplits() {
        let splits = WorkoutDetails.splits(from: start, stretches: [.init(time: time(0, 1200), meters: 3000)], total: 3000, beats: [], pauses: [], every: 1000)
        #expect(splits.map { $0.seconds.rounded() } == [400, 400, 400] && splits.allSatisfy { $0.averageHeartRate == nil && $0.meters == nil })
    }
    @Test func aMarathonHasTwentySixMilesAndABit() {
        let splits = WorkoutDetails.splits(from: start, stretches: steady(42195), total: 42195, beats: [], pauses: [], every: 1609.344)
        #expect(splits.count == 27 && splits[25].meters == nil)
        let rest: Double = splits.last?.meters ?? 0, seconds: Double = splits.map(\.seconds).reduce(0, +)
        #expect(abs(rest - 352) < 1)
        #expect(abs(seconds - 16878) < 1)
    }
    @Test func pausesDontSlowASplit() {
        let stretches: [WorkoutDetails.Stretch] = [.init(time: time(0, 200), meters: 500), .init(time: time(500, 700), meters: 500)]
        let splits = WorkoutDetails.splits(from: start, stretches: stretches, total: 1000, beats: [], pauses: [time(200, 500)], every: 1000)
        #expect(splits.map { $0.seconds.rounded() } == [400])
    }
    @Test func automaticPausesCountOnlyWhenTheWorkoutLeavesThemOut() {
        let manual = [time(100, 200)], automatic = [time(150, 260)]
        #expect(WorkoutDetails.pauses(manual: manual, automatic: automatic, elapsed: 1000, active: 900) == manual)
        #expect(WorkoutDetails.pauses(manual: manual, automatic: automatic, elapsed: 1000, active: 840) == [time(100, 260)])
    }
    @Test func piecesThatDontAddUpGiveNoSplits() {
        #expect(WorkoutDetails.splits(from: start, stretches: steady(2500), total: 5000, beats: [], pauses: [], every: 1000).isEmpty)
        #expect(WorkoutDetails.splits(from: start, stretches: [], total: 5000, beats: [], pauses: [], every: 1000).isEmpty)
    }
}

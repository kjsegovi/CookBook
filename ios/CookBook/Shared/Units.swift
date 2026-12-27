import Foundation

/// Amounts are saved in milliliters and kilograms, and shown the way this phone's region writes them.
struct Units: Sendable {
    let isUS: Bool
    init(_ locale: Locale = .current) { isUS = locale.measurementSystem == .us }

    var volumeName: String { isUS ? "oz" : "ml" }
    var weightName: String { isUS ? "lb" : "kg" }
    func volume(_ milliliters: Double) -> Double { isUS ? milliliters / Self.ounce : milliliters }
    func milliliters(_ shown: Double) -> Double { isUS ? shown * Self.ounce : shown }
    func weight(_ kilograms: Double) -> Double { isUS ? kilograms / Self.pound : kilograms }
    func kilograms(_ shown: Double) -> Double { isUS ? shown * Self.pound : shown }

    func volumeText(_ milliliters: Double) -> String { volume(milliliters).formatted(.number.precision(.fractionLength(0))) + " " + volumeName }
    func weightText(_ kilograms: Double) -> String { weight(kilograms).formatted(.number.precision(.fractionLength(1))) + " " + weightName }

    /// A mile or a kilometer, in meters.
    var splitLength: Double { isUS ? 1609.344 : 1000 }
    func distanceText(_ meters: Double) -> String { (meters / splitLength).formatted(.number.precision(.fractionLength(1))) + (isUS ? " mi" : " km") }

    /// The three sizes on the water buttons, in milliliters.
    var glasses: [(name: String, milliliters: Double)] {
        isUS ? [("Glass", milliliters(8)), ("Can", milliliters(12)), ("Bottle", milliliters(16))] : [("Glass", 250), ("Can", 330), ("Bottle", 500)]
    }
    private static let ounce = 29.5735295625, pound = 0.45359237
}

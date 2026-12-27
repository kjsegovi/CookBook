import AppIntents
import Observation
import WidgetKit

/// Where a widget or control asks the app to go.
enum AppPlace: String, Sendable {
    case today, movement, barcode = "add/barcode", photo = "add/photo", search = "add/search", dinner = "add/dinner", tonight
    /// Each build has its own link name, so a test build never opens the real app.
    private static let scheme = Bundle.main.object(forInfoDictionaryKey: "AppLink") as? String ?? "healthytracking"
    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }
    init?(url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        self.init(rawValue: (url.host() ?? "") + url.path())
    }
}

/// Holds that place until the screen that shows it is ready.
@MainActor @Observable final class Wayfinder {
    static let shared = Wayfinder()
    var place: AppPlace?
}

/// Adds water without opening the app. The app takes it in the next time it runs.
struct AddWaterIntent: AppIntent {
    static let title: LocalizedStringResource = "Add water"
    static let description = IntentDescription("Adds water to today without opening the app.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Milliliters", inclusiveRange: (1, 5000)) var milliliters: Double
    init() {}
    init(milliliters: Double) { self.milliliters = milliliters }

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$milliliters) ml of water") }

    func perform() async throws -> some IntentResult {
        guard GlanceBox.shared.addWater(milliliters) != nil else { throw AddWaterProblem.signedOut }
        WidgetCenter.shared.reloadAllTimelines()
        await MainActor.run { NotificationCenter.default.post(name: .waitingChanged, object: nil) }
        return .result()
    }
}
enum AddWaterProblem: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    var localizedStringResource: LocalizedStringResource { "Open HealthyTracking and sign in first." }
}
extension Notification.Name { static let waitingChanged = Notification.Name("waitingChanged") }

/// Opens the app with the barcode scanner ready.
struct ScanFoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan food"
    static let description = IntentDescription("Opens the barcode scanner.")
    static let supportedModes: IntentModes = .foreground
    @MainActor func perform() async throws -> some IntentResult {
        Wayfinder.shared.place = .barcode
        return .result()
    }
}

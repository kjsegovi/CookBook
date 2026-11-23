import SwiftUI
import ComposeApp

@main
struct iOSApp: App {
    // One container for the app's lifetime; the backend comes from the build configuration (Config/*.xcconfig).
    private let container: AppContainer = {
        let info = Bundle.main.infoDictionary ?? [:]
        func value(_ key: String) -> String { info[key] as? String ?? "" }
        return MainViewControllerKt.makeAppContainer(
            supabaseUrl: value("CookbookSupabaseURL"),
            publishableKey: value("CookbookPublishableKey"),
            publicAppUrl: value("CookbookPublicAppURL"),
            build: value("CookbookBuild")
        )
    }()

    var body: some Scene {
        WindowGroup {
            ContentView(container: container)
                .ignoresSafeArea()
        }
    }
}

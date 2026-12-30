import XCTest

/// Walks through the app with the made-up data from tests/fixtures, and keeps a picture of each screen.
/// Run with `sh ios/test-screens.sh`.
@MainActor final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
        signInIfNeeded()
    }
    private func signInIfNeeded() {
        let email = app.textFields["Email"]
        guard email.waitForExistence(timeout: 8) else { return }
        email.tap()
        email.typeText("qa@example.test")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("local-qa-password\n")
        // iOS may offer to save the password.
        let later = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]
        if later.waitForExistence(timeout: 5) { later.tap() }
    }
    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testTabs() {
        for name in ["Today", "Plan", "Recipes", "Shop", "Progress"] {
            let tab = app.buttons[name].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 10), name)
            tab.tap()
            picture(name)
        }
        print(app.debugDescription)
    }
}

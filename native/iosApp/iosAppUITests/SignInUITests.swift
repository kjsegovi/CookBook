import XCTest

/// Runs against the Local configuration: start `node tests/fixtures/preview-backend.mjs` first.
/// Set COOKBOOK_SCREENSHOT_DIR (TEST_RUNNER_COOKBOOK_SCREENSHOT_DIR with xcodebuild) to save a screenshot there.
final class SignInUITests: XCTestCase {
    func testSignInListsTheRecipes() throws {
        let app = XCUIApplication()
        app.launch()

        // Compose text fields appear as text views, labelled by their field label.
        let email = app.textViews["Email address"]
        if !email.waitForExistence(timeout: 20) {
            // Already signed in from an earlier run.
            XCTAssertTrue(app.staticTexts["54 recipes"].waitForExistence(timeout: 20))
            save(name: "task-1-ios-recipes")
            return
        }
        email.tap()
        app.typeText("qa@example.test")
        // Type into the focused field: a field's label changes once it has text.
        let password = app.textViews["Password"]
        password.tap()
        // Return is the keyboard's Go key, which signs in (the button sits under the keyboard).
        app.typeText("local-qa-password\n")

        XCTAssertTrue(app.staticTexts["54 recipes"].waitForExistence(timeout: 30), "the 54 synthetic recipes are listed")
        XCTAssertTrue(app.staticTexts["[Sample] Lemon rice bowl"].exists)
        save(name: "task-1-ios-recipes")
    }

    private func save(name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["COOKBOOK_SCREENSHOT_DIR"], !dir.isEmpty {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }
}

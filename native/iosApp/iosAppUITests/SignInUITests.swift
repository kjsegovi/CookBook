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
            showRecipes(in: app)
            return
        }
        email.tap()
        app.typeText("qa@example.test")
        // Type into the focused field: a field's label changes once it has text.
        let password = app.textViews["Password"]
        password.tap()
        // Return is the keyboard's Go key, which signs in (the button sits under the keyboard).
        app.typeText("local-qa-password\n")

        showRecipes(in: app)
    }

    /// The signed-in frame opens on Home; the Recipes tab lists the 54 synthetic recipes.
    private func showRecipes(in app: XCUIApplication) {
        // Headings are exposed as plain elements; the tabs carry their test tags as identifiers.
        XCTAssertTrue(app.otherElements["Your kitchen, all together."].waitForExistence(timeout: 30), "the frame opens on Home")
        let tab = app.buttons["tab-recipes"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "the bottom tab bar is there")
        tab.tap()
        XCTAssertTrue(app.staticTexts["54 recipes, ready for whatever sounds good."].waitForExistence(timeout: 10), "the 54 synthetic recipes are counted")
        XCTAssertTrue(app.staticTexts["[Sample] Lemon rice bowl"].exists)
        save(name: "task-2-ios")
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

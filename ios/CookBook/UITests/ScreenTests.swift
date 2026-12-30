import XCTest

/// Walks through the app with the made-up data from tests/fixtures, and keeps a picture of each screen.
/// Run with `sh ios/test-screens.sh`.
@MainActor final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        XCUIDevice.shared.appearance = .light
        app = XCUIApplication()
    }
    private func open(_ arguments: [String] = []) {
        app.launchArguments = arguments
        app.launch()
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
        XCTAssertTrue(button("Goals and privacy").waitForExistence(timeout: 20))
    }
    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func button(startingWith name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch }
    /// Scrolls until something can be tapped, then taps it.
    private func tap(_ element: XCUIElement, _ name: String = "") {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        if element.exists, element.isHittable { element.tap() } else { XCTFail("Can’t tap \(name.isEmpty ? element.description : name)") }
    }
    private func goBack() {
        let back = app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'Back','Today','Plan','Progress'}")).firstMatch
        tap(back, "Back")
    }

    func test1Pictures() {
        open()
        picture("01 Today")
        print(app.debugDescription)
        app.swipeUp(); picture("02 Today, further down")
        tap(button("View diary")); picture("03 Diary")
        print(app.debugDescription)
        app.swipeUp(); picture("04 Diary, further down")
        goBack()
        app.swipeDown(); app.swipeDown()
        tap(button(startingWith: "Calories")); picture("05 Nutrition")
        tap(button("Macros")); picture("06 Nutrition macros")
        goBack()
        for name in ["Plan", "Groceries", "Progress"] {
            tap(button(name))
            picture("1 \(name)")
            app.swipeUp(); picture("1 \(name), further down")
        }
        tap(button("Plan")); app.swipeDown(); app.swipeDown()
        tap(button("View all")); picture("2 This week")
        tap(button("Today"))
        XCTAssertTrue(button("Goals and privacy").waitForExistence(timeout: 5))
    }
    func test2LogsAMealInOneVisit() {
        open()
        tap(button("Add food")); picture("30 Add food")
        print(app.debugDescription)
        for tab in ["My meals", "My recipes", "My foods"] { tap(button(tab)); picture("31 \(tab)") }
        tap(button("Done"))
        tap(button("Log lunch"))
        for food in ["Blueberries", "Granola", "Protein bar"] {
            tap(button("Add \(food)"))
            XCTAssertTrue(button("Added \(food)").waitForExistence(timeout: 3), food)
        }
        picture("32 Three foods added")
        tap(button(startingWith: "Granola")); picture("33 Food details")
        app.swipeUp(); picture("34 Food details, further down")
        goBack()
        // The check takes a food back.
        tap(button("Added Protein bar"))
        XCTAssertTrue(button("Add Protein bar").waitForExistence(timeout: 3))
        tap(button("Done"))
        tap(button("View diary"))
        XCTAssertTrue(button(startingWith: "Blueberries").waitForExistence(timeout: 5))
        picture("35 Diary with more lunch")
        tap(button("Copy from")); picture("36 Copy from")
        tap(button("Close"))
        tap(button("Edit")); picture("37 Edit the diary")
    }
    func test3LogsThePlannedDinner() {
        open()
        let log = button(startingWith: "Log Turkey")
        tap(log, "Log it")
        XCTAssertTrue(log.waitForNonExistence(timeout: 5))
        picture("40 Planned dinner logged")
    }
    func test4DarkAndLargeText() {
        XCUIDevice.shared.appearance = .dark
        open()
        picture("50 Today, dark")
        tap(button("Progress")); picture("51 Progress, dark")
        tap(button("Add food")); picture("52 Add food, dark")
        XCUIDevice.shared.appearance = .light
        app.terminate()
        open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        picture("53 Today, large text")
        app.swipeUp(); picture("54 Today, large text, further down")
        tap(button("View diary")); picture("55 Diary, large text")
        tap(button("Progress")); picture("56 Progress, large text")
        tap(button("Plan")); picture("57 Plan, large text")
        tap(button("Add food")); picture("58 Add food, large text")
    }
}

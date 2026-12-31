import XCTest

/// Walks through the app with the made-up data from tests/fixtures, and keeps a picture of each screen.
/// Run with `sh ios/test-screens.sh`.
@MainActor final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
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
        // The first request of a simulator that has just started can take longer than the app waits. Like a person would, sign in again then.
        for attempt in 1...3 {
            password.tap()
            password.typeText("local-qa-password\n")
            if button("Goals and privacy").waitForExistence(timeout: 30) { break }
            guard attempt < 3, app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'can’t be reached'")).firstMatch.exists else { return XCTFail("Can’t sign in") }
            print("TEST the app couldn’t reach the server, signing in again")
        }
        // iOS offers to save the password, sometimes only after a while.
        let later = [XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"], app.buttons["Not Now"]]
        for _ in 0..<20 {
            if let shown = later.first(where: \.exists) { shown.tap(); break }
            Thread.sleep(forTimeInterval: 1)
        }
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
    private func tap(_ element: XCUIElement, _ name: String = "", above cover: XCUIElement? = nil) {
        _ = element.waitForExistence(timeout: 5)
        func isInView() -> Bool { element.exists && element.isHittable && (cover.map { !$0.exists || element.frame.midY < $0.frame.minY } ?? true) }
        for turn in 0..<12 {
            if isInView() { break }
            // Back up when it is above the page. A list leaves out rows that are far away, so then look below first and above after that.
            if element.exists ? element.frame.midY < 60 : turn >= 4 { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        if isInView() { return element.tap() }
        XCTFail("Can’t tap \(name.isEmpty ? element.description : name)")
        for line in app.debugDescription.split(separator: "\n") where line.contains("Button,") { print("TREE \(line)") }
    }
    /// Taps a row of Add food once it is above the buttons at the bottom. A row further down can lie past the edge of the sheet, where a tap closes it.
    private func tapFood(_ element: XCUIElement) { tap(element, above: button("Log water")) }
    private func goBack() {
        let back = app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Back'")).firstMatch
        tap(back, "Back")
    }

    func test1Pictures() {
        open()
        picture("01 Today")
        app.swipeUp(); picture("02 Today, further down")
        tap(button("View diary")); picture("03 Diary")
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
        for tab in ["My meals", "My recipes", "My foods"] { tap(button(tab)); picture("31 \(tab)") }
        tap(button("Done"))
        tap(button("Log lunch"))
        for food in ["Protein bar", "Blueberries", "Granola"] {
            tapFood(button("Add \(food)"))
            XCTAssertTrue(button("Added \(food)").waitForExistence(timeout: 3), food)
        }
        picture("32 Three foods added")
        tapFood(button(startingWith: "Granola")); picture("33 Food details")
        app.swipeUp(); picture("34 Food details, further down")
        goBack()
        // The check takes a food back.
        app.swipeDown(); app.swipeDown()
        tapFood(button("Added Protein bar"))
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
    func test4LargeText() {
        open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        picture("60 Today, large text")
        app.swipeUp(); picture("61 Today, large text, further down")
        tap(button("View diary")); picture("62 Diary, large text")
        tap(button("Progress")); picture("63 Progress, large text")
        tap(button("Plan")); picture("64 Plan, large text")
        tap(button("Add food")); picture("65 Add food, large text")
    }
    /// Run by itself, with the simulator set to dark.
    func test5Dark() {
        open()
        picture("50 Today, dark")
        tap(button("View diary")); picture("51 Diary, dark")
        tap(button("Plan")); picture("52 Plan, dark")
        tap(button("Progress")); picture("53 Progress, dark")
        tap(button("Add food")); picture("54 Add food, dark")
        tapFood(button(startingWith: "Granola")); picture("55 Food details, dark")
    }
    /// Run by itself on an iPad, turned to be about as wide as an opened iPhone Duo.
    func test6Wide() {
        XCUIDevice.shared.orientation = .landscapeLeft
        open()
        picture("70 Today and diary, wide")
        tap(button("Log food for lunch")); picture("71 Add food, wide")
        tapFood(button("Add Granola"))
        tapFood(button(startingWith: "Granola")); picture("72 Food details, wide")
        goBack()
        tap(button("Done")); picture("73 Today with granola, wide")
        for name in ["Plan", "Groceries", "Progress"] { tap(button(name)); picture("74 \(name), wide") }
        tap(button("Add food")); picture("75 Add food from the tabs, wide")
    }
}

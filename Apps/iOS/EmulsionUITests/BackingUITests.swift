import XCTest

/// The film backing beside Halation (MOV-143): removed, Halation at 100, then put back.
final class BackingUITests: XCTestCase {
    /// The sample with lamps, last by file name.
    private static let streetLights = 2

    @MainActor
    func testRemovingAndRestoringTheBacking() throws {
        let app = try XCUIApplication.launchSampleLibrary()
        defer { app.removeSamples() }
        let ruler = openHalation(in: app)
        let backing = app.buttons["Film Backing"]
        XCTAssertEqual(backing.value as? String, "Anti-Halation", "The default stays")

        for _ in 0..<6 where ruler.value as? String != "+100" {
            // The vertical ruler rises upward, the horizontal one leftward.
            let isVertical = ruler.frame.height > ruler.frame.width
            let (from, to) =
                isVertical
                ? (CGVector(dx: 0.5, dy: 0.9), CGVector(dx: 0.5, dy: 0.3)) : (CGVector(dx: 0.9, dy: 0.7), CGVector(dx: 0.05, dy: 0.7))
            ruler.coordinate(withNormalizedOffset: from).press(forDuration: 0.05, thenDragTo: ruler.coordinate(withNormalizedOffset: to))
        }
        XCTAssertEqual(ruler.value as? String, "+100")
        sleep(2)
        try keepProof(app, named: "Backing 1 anti-halation at 100")

        choose("No Backing", in: app)
        sleep(3)
        try keepProof(app, named: "Backing 2 none at 100")
        XCTAssertEqual(ruler.value as? String, "+100", "The amount stays")

        choose("Anti-Halation", in: app)
        try keepProof(app, named: "Backing 3 restored")
    }

    /// The backing stays reachable beside the ruler at the largest text size.
    @MainActor
    func testBackingAtTheLargestTextSize() throws {
        let app = try XCUIApplication.launchSampleLibrary(XCUIApplication.Presentation.largestText)
        defer { app.removeSamples() }
        _ = openHalation(in: app)
        XCTAssertTrue(app.buttons["Film Backing"].isHittable)
        try keepProof(app, named: "Backing at the largest text")
        choose("No Backing", in: app)
    }

    /// Opens the street lights' Halation ruler, checking the backing appears only with it.
    @MainActor
    private func openHalation(in app: XCUIApplication) -> XCUIElement {
        app.openPhoto(at: Self.streetLights)
        let ruler = app.otherElements.matching(identifier: AccessibilityID.adjustmentRuler)
            .matching(NSPredicate(format: "label == 'Halation'")).firstMatch
        // Unfolded, the adjustments show without the button.
        let anyRuler = app.otherElements[AccessibilityID.adjustmentRuler].firstMatch
        if !anyRuler.waitForExistence(timeout: 2) || !anyRuler.isHittable { app.buttons["Adjust"].tap() }
        let backing = app.buttons["Film Backing"]
        XCTAssertFalse(backing.exists, "Exposure has no backing")
        if app.buttons["Choose Adjustment"].exists {
            app.buttons["Choose Adjustment"].tap()
        } else {
            app.buttons["Adjustment group"].tap()
            app.buttons["Texture"].tap()
        }
        app.buttons["Halation"].tap()
        XCTAssertTrue(ruler.waitForExistence(timeout: 5))
        XCTAssertTrue(backing.waitForExistence(timeout: 5))
        return ruler
    }

    @MainActor
    private func choose(_ title: String, in app: XCUIApplication) {
        let backing = app.buttons["Film Backing"]
        backing.tap()
        let option = app.buttons[title]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        keepScreenshot(app, named: "Backing menu")
        option.tap()
        expectation(for: NSPredicate(format: "value == %@", title), evaluatedWith: backing)
        waitForExpectations(timeout: 5)
    }
}

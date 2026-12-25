import XCTest

/// Needs a RAW photo in the proof app's library (MOV-137); see Apps/iOS/AGENTS.md.
final class WhiteBalanceUITests: XCTestCase {
    @MainActor
    func testRAWPhotoWhiteBalanceRulers() throws {
        let app = XCUIApplication.launchLibrary()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        // A library folder filled by hand has no index, which the app reports once.
        if app.alerts.buttons["OK"].waitForExistence(timeout: 2) { app.alerts.buttons["OK"].tap() }
        let photo = app.photos.firstMatch
        guard photo.waitForExistence(timeout: 2) else { throw XCTSkip("Needs a RAW photo in the library.") }
        app.openFirstPhoto()
        _ = app.showAdjustments()
        app.adjustmentPicker.tap()
        keepScreenshot(app, named: "WB 0 Adjustment groups")
        // The compact panel's menu picks the group, Duo's vertical panel's the control.
        let whiteBalance = app.buttons.matching(NSPredicate(format: "label IN {'White Balance', 'Temperature'}")).firstMatch
        guard whiteBalance.waitForExistence(timeout: 2) else {
            throw XCTSkip("The first photo isn't RAW: white balance doesn't apply to it.")
        }
        whiteBalance.tap()

        let temperature = app.ruler("Temperature")
        XCTAssertTrue(temperature.waitForExistence(timeout: 5))
        let asShot = try XCTUnwrap(temperature.value as? String)
        XCTAssertTrue(asShot.hasSuffix("kelvin"), "VoiceOver hears the unit: \(asShot)")
        let reset = app.buttons["Reset Edits"]
        XCTAssertFalse(reset.isEnabled, "As shot is not an edit")
        sleep(2)
        keepScreenshot(app, named: "WB 1 As shot")

        temperature.scrub(by: -120)
        XCTAssertNotEqual(temperature.value as? String, asShot)
        XCTAssertTrue(reset.isEnabled)
        sleep(2)
        keepScreenshot(app, named: "WB 2 Temperature lowered")

        temperature.doubleTapRuler()
        XCTAssertEqual(temperature.value as? String, asShot, "A double tap returns the ruler to as shot")
        XCTAssertFalse(reset.isEnabled, "Back at as shot the photo is unedited")

        let tint = app.selectRuler("White Balance Tint", in: "White Balance")
        tint.scrub(by: 120)
        XCTAssertTrue(reset.isEnabled)
        sleep(2)
        keepScreenshot(app, named: "WB 3 Tint raised")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertTrue(tint.exists, "The panel keeps its ruler when the layout changes")
        keepScreenshot(app, named: "WB 4 Landscape")
        XCUIDevice.shared.orientation = .portrait
        reset.tap()
        XCTAssertFalse(reset.isEnabled)
    }

    @MainActor
    func testInspectorShowsWhiteBalanceRulers() throws {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.componentGalleryArguments
        app.launch()
        let rulers = app.otherElements.matching(identifier: AccessibilityID.adjustmentRuler)
        let temperature = rulers.matching(NSPredicate(format: "label == 'Temperature'")).firstMatch
        let tint = rulers.matching(NSPredicate(format: "label == 'White Balance Tint'")).firstMatch
        XCTAssertTrue(app.staticTexts["White Balance"].waitForExistence(timeout: 5))
        for _ in 0..<4 where !tint.isHittable { app.swipeUp() }
        XCTAssertTrue(temperature.exists)
        XCTAssertTrue(tint.isHittable)
        XCTAssertEqual(temperature.value as? String, "5,200 kelvin")
        XCTAssertEqual(tint.value as? String, "+8")
        keepScreenshot(app, named: "WB 5 Inspector")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
    }
}

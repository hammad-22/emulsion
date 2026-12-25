import XCTest

/// Library to Photos in whichever layout the screen gets: straight to the editor on a compact screen, through the
/// preview pane on the expanded canvas.
final class EditAndExportUITests: XCTestCase {
    @MainActor
    func testEditCompareAndSaveToPhotos() throws {
        let app = try XCUIApplication.launchSampleLibrary()
        defer { app.removeSamples() }
        keepScreenshot(app, named: "Export 1 Library")
        let isExpanded = app.expectsExpandedCanvas
        XCTAssertEqual(app.buttons["Edit Photo"].waitForExistence(timeout: 5), isExpanded, "Preview pane in \(app.frame.size)")
        if isExpanded { XCTAssertTrue(app.descendants(matching: .any)["Selected photo"].firstMatch.waitForExistence(timeout: 10)) }
        app.openFirstPhoto()

        let exposure = app.otherElements.matching(identifier: AccessibilityID.adjustmentRuler)
            .matching(NSPredicate(format: "label == 'Exposure'")).firstMatch
        if isExpanded {
            XCTAssertTrue(exposure.waitForExistence(timeout: 5), "The expanded editor opens with its controls")
        } else {
            app.buttons["Adjust"].tap()
            XCTAssertTrue(exposure.waitForExistence(timeout: 5))
        }
        let reset = app.buttons["Reset Edits"]
        XCTAssertEqual(exposure.value as? String, "0.0 EV")
        XCTAssertFalse(reset.isEnabled)
        raise(exposure)
        let edited = try XCTUnwrap(exposure.value as? String)
        XCTAssertTrue(edited.hasPrefix("+"), "Scrubbing raised the exposure: \(edited)")
        XCTAssertTrue(reset.isEnabled)
        sleep(2)
        keepScreenshot(app, named: "Export 2 Edited")

        let compare = app.buttons["Compare"]
        let original = app.staticTexts["Original"]
        compare.tap()
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        sleep(1)
        keepScreenshot(app, named: "Export 3 Original")
        compare.tap()
        XCTAssertTrue(original.waitForNonExistence(timeout: 5))
        XCTAssertEqual(exposure.value as? String, edited, "Comparing keeps the edit")

        app.buttons["Save to Photos"].tap()
        app.allowPhotoLibraryAdds()
        let saved = app.alerts["Saved to Photos"]
        XCTAssertTrue(saved.waitForExistence(timeout: 20))
        keepScreenshot(app, named: "Export 4 Saved")
        saved.buttons["OK"].tap()
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
    }

    /// Up on a vertical ruler, left on a horizontal one.
    @MainActor
    private func raise(_ ruler: XCUIElement) {
        let isVertical = ruler.frame.height > ruler.frame.width
        let start = ruler.coordinate(withNormalizedOffset: isVertical ? CGVector(dx: 0.5, dy: 0.6) : CGVector(dx: 0.6, dy: 0.7))
        let end = ruler.coordinate(withNormalizedOffset: isVertical ? CGVector(dx: 0.5, dy: 0.4) : CGVector(dx: 0.4, dy: 0.7))
        start.press(forDuration: 0.05, thenDragTo: end)
    }
}

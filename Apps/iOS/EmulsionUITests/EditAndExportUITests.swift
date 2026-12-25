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

        if isExpanded {
            XCTAssertTrue(app.ruler("Exposure").waitForExistence(timeout: 5), "The expanded editor opens with its controls")
        }
        let exposure = app.showAdjustments()
        let reset = app.buttons["Reset Edits"]
        XCTAssertEqual(exposure.value as? String, "0.0 EV")
        XCTAssertFalse(reset.isEnabled)
        exposure.scrub(bySteps: 6)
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
}

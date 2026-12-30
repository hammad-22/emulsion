import XCTest

@MainActor
final class LibraryBatchUITests: XCTestCase {
    func testSelectionActions() throws {
        continueAfterFailure = false
        let app = try XCUIApplication.launchSampleLibrary(["-format", "jpeg"])
        emptyLibraryAfterwards(app)
        app.buttons["Select"].tap()
        let first = app.photos.element(boundBy: 0)
        let second = app.photos.element(boundBy: 1)
        first.tap()
        second.tap()
        keepScreenshot(app, named: "Two photos selected")
        let edits = app.buttons["Edits"]
        XCTAssertTrue(edits.waitForExistence(timeout: 3))
        edits.tap()
        XCTAssertFalse(app.buttons["Copy Edits"].isEnabled)
        app.buttons["Apply Look"].tap()
        app.buttons["Warm Light"].tap()
        checkSummary(app)
        XCTAssertTrue((first.value as? String)?.contains("Edited") == true)
        second.tap()
        edits.tap()
        app.buttons["Copy Edits"].tap()
        XCTAssertTrue(app.alerts["Edits Copied"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()
        XCTAssertFalse(first.isSelected)
        second.tap()
        let third = app.photos.element(boundBy: 2)
        XCTAssertFalse((third.value as? String)?.contains("Edited") == true)
        third.tap()
        edits.tap()
        app.buttons["Paste Edits"].tap()
        checkSummary(app)
        XCTAssertTrue((third.value as? String)?.contains("Edited") == true)
        app.buttons["Save to Photos"].tap()
        app.allowPhotoLibraryAdds()
        checkSummary(app)

        app.buttons["Share"].tap()
        XCTAssertTrue(app.staticTexts["2 completed, 0 failed."].waitForExistence(timeout: 30))
        keepScreenshot(app, named: "Ready to share")
        app.buttons["Share…"].tap()
        let twoImages = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] '2 Images' OR label CONTAINS[c] '2 Photos' OR label CONTAINS[c] '2 Items'")
        ).firstMatch
        let opened = twoImages.waitForExistence(timeout: 10)
        keepScreenshot(app, named: "Share sheet")
        XCTAssertTrue(opened)
    }

    private func checkSummary(_ app: XCUIApplication) {
        XCTAssertTrue(app.alerts.staticTexts["2 completed, 0 failed."].waitForExistence(timeout: 30))
        app.alerts.buttons["OK"].tap()
    }
}

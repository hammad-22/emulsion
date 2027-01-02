import XCTest

@MainActor
final class LibraryBatchUITests: XCTestCase {
    func testBatchLocksSelectionUntilCanceled() throws {
        let app = try XCUIApplication.launchSampleLibrary([LaunchArgument.slowBatch])
        emptyLibraryAfterwards(app)
        app.buttons["Select"].tap()
        app.photos.firstMatch.tap()
        let done = app.buttons["Done"]
        let delete = app.buttons["Delete"]
        XCTAssertTrue(done.isEnabled && delete.isEnabled)
        app.buttons["Share"].tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        keepScreenshot(app, named: "Active batch")
        XCTAssertFalse(done.isEnabled)
        XCTAssertFalse(delete.isEnabled)
        XCTAssertEqual(done.identifier, "Awake")
        cancel.tap()
        XCTAssertTrue(app.alerts["Canceled"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.alerts.staticTexts["Nothing was shared."].exists)
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(done.isEnabled && delete.isEnabled)
        XCTAssertEqual(done.identifier, "AutoLock")
    }

    func testUndoLookFromSummary() throws {
        let app = try XCUIApplication.launchSampleLibrary()
        emptyLibraryAfterwards(app)
        app.buttons["Select"].tap()
        let first = app.photos.element(boundBy: 0)
        let second = app.photos.element(boundBy: 1)
        first.tap()
        second.tap()
        app.buttons["Edits"].tap()
        app.buttons["Apply Look"].tap()
        app.buttons["Warm Light"].tap()
        XCTAssertTrue(app.alerts["Apply Edits"].waitForExistence(timeout: 5))
        keepScreenshot(app, named: "Look summary")
        guard app.alerts.buttons["Undo"].exists else { return XCTFail("Missing batch undo") }
        app.alerts.buttons["Undo"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse((first.value as? String)?.contains("Edited") == true)
        XCTAssertFalse((second.value as? String)?.contains("Edited") == true)
        keepScreenshot(app, named: "Restored edits")
    }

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
        XCTAssertTrue(app.alerts.buttons["Undo"].waitForExistence(timeout: 5))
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

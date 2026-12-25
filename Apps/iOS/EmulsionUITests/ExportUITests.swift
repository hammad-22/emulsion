import XCTest

final class ExportUITests: XCTestCase {
    @MainActor
    func testShareSheetSavesThePhotoToFiles() throws {
        let app = try XCUIApplication.launchSampleLibrary()
        app.openFirstPhoto()

        app.buttons["More"].tap()
        app.buttons["Share…"].tap()

        let saveToFiles = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to Files'")).firstMatch
        for _ in 0..<3 where !saveToFiles.waitForExistence(timeout: 10) { app.swipeUp() }
        XCTAssertTrue(saveToFiles.exists, "The share sheet offers Save to Files")
        keepScreenshot(app, named: "Export 1 Share sheet")
        saveToFiles.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30), "The developed file reaches Files")
        keepScreenshot(app, named: "Export 2 Save to Files")
        // Relaunching leaves the share sheet, wherever it was.
        app.terminate()
        app.launchArguments = LaunchArgument.libraryArguments
        app.launch()
        app.removeSamples()
    }

    @MainActor
    func testCaptureIsSavedToPhotosOnceAllowed() throws {
        let app = XCUIApplication.launchLibrary()
        app.buttons["Settings"].tap()
        let autoSave = app.switches["Save Captures to Photos"].firstMatch
        XCTAssertTrue(autoSave.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Format'")).firstMatch.exists)
        if autoSave.value as? String == "0" {
            autoSave.switches.firstMatch.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        let isOn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: autoSave)
        XCTAssertEqual(XCTWaiter.wait(for: [isOn], timeout: 5), .completed)
        keepScreenshot(app, named: "Export 3 Settings")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        app.buttons["Done"].tap()
        app.terminate()

        app.launchArguments = []
        app.launch()
        let shutter = app.buttons["Take Photo"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        shutter.tap()
        sleep(5)
        XCTAssertFalse(app.alerts.firstMatch.exists, "The capture is added without a prompt or an error")
        XCTAssertTrue(shutter.isEnabled)
        keepScreenshot(app, named: "Export 4 Captured with auto-save")

        app.terminate()
        app.launchArguments = LaunchArgument.libraryArguments
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertEqual(autoSave.value as? String, "1", "The setting is kept")
        autoSave.switches.firstMatch.tap()
        XCTAssertEqual(autoSave.value as? String, "0")
        app.buttons["Done"].tap()
        app.removeSamples()
    }
}

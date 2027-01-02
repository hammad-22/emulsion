import XCTest

final class ExportUITests: XCTestCase {
    @MainActor
    func testShareSheetSavesThePhotoToFiles() throws {
        let app = try XCUIApplication.launchSampleLibrary()
        emptyLibraryAfterwards(app)
        keepScreenshot(app, named: "Export 0 Library")
        app.openFirstPhoto()

        app.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Share…"].waitForExistence(timeout: 5))
        keepScreenshot(app, named: "Export 0 More menu")
        app.buttons["Share…"].tap()

        let saveToFiles = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to Files'")).firstMatch
        // The sheet lists it behind its own More (View More on iOS 27) when the row is full.
        let moreActions = app.cells.matching(identifier: "actionGroupCell").matching(NSPredicate(format: "label IN {'More', 'View More'}"))
            .firstMatch
        XCTAssertTrue(moreActions.waitForExistence(timeout: 30) || saveToFiles.exists, "The share sheet opens")
        keepScreenshot(app, named: "Export 1 Share sheet")
        if !saveToFiles.exists { moreActions.tap() }
        XCTAssertTrue(saveToFiles.waitForExistence(timeout: 10), "The share sheet offers Save to Files")
        saveToFiles.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30), "The developed file reaches Files")
        keepScreenshot(app, named: "Export 2 Save to Files")
    }

    /// Even after a failure: later tests skip a library that has photos.
    @MainActor
    private func emptyLibraryAfterwards(_ app: XCUIApplication) {
        addTeardownBlock { @MainActor in
            // Relaunching leaves the share sheet or alert, wherever it was.
            app.terminate()
            app.launchArguments = LaunchArgument.libraryArguments
            app.launch()
            app.removeSamples()
        }
    }

    @MainActor
    func testCaptureIsSavedToPhotosOnceAllowed() throws {
        // Skips a library that has photos: the teardown empties it.
        let app = try XCUIApplication.launchEmptyLibrary()
        emptyLibraryAfterwards(app)
        app.buttons["Settings"].tap()
        let autoSave = app.switches["Save Captures to Photos"].firstMatch
        XCTAssertTrue(autoSave.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Format'")).firstMatch.exists)
        turnOn(autoSave)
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
    }

    @MainActor
    func testSavingWithoutPhotosAccessOffersSettings() throws {
        let app = try XCUIApplication.launchSampleLibrary()
        emptyLibraryAfterwards(app)
        app.terminate()
        app.resetAuthorizationStatus(for: .photos)
        addTeardownBlock { @MainActor in app.resetAuthorizationStatus(for: .photos) }
        app.launchArguments = LaunchArgument.libraryArguments
        app.launch()
        app.openFirstPhoto()
        app.buttons["Save to Photos"].tap()
        let refuse = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        XCTAssertTrue(refuse.waitForExistence(timeout: 60), "Photos asks")
        refuse.tap()

        let error = app.alerts.matching(NSPredicate(format: "label BEGINSWITH 'Allow Emulsion to add photos'")).firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 20))
        keepScreenshot(app, named: "Export 7 Photos access denied")
        let openSettings = error.buttons["Open Settings"]
        guard openSettings.exists else { return XCTFail("The alert offers Settings") }
        XCTAssertTrue(error.buttons["OK"].exists)
        openSettings.tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10))
        settings.terminate()
    }

    /// Access is taken back after the setting was turned on.
    @MainActor
    func testRefusedCaptureTurnsAutoSaveOffAndSaysSo() throws {
        let app = try XCUIApplication.launchEmptyLibrary()
        emptyLibraryAfterwards(app)
        app.buttons["Settings"].tap()
        let autoSave = app.switches["Save Captures to Photos"].firstMatch
        turnOn(autoSave)
        app.buttons["Done"].tap()
        app.terminate()
        app.resetAuthorizationStatus(for: .photos)
        addTeardownBlock { @MainActor in app.resetAuthorizationStatus(for: .photos) }

        app.launchArguments = []
        app.launch()
        let shutter = app.buttons["Take Photo"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        shutter.tap()
        // Nothing in the app is tapped while Photos asks: XCTest would answer for us, with Allow.
        let refuse = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        XCTAssertTrue(refuse.waitForExistence(timeout: 60), "Photos asks again")
        refuse.tap()

        let error = app.alerts.matching(NSPredicate(format: "label BEGINSWITH 'Save Captures to Photos is now off'")).firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.buttons["Open Settings"].exists)
        keepScreenshot(app, named: "Export 5 Refused")
        error.buttons["OK"].tap()

        app.terminate()
        app.launchArguments = LaunchArgument.libraryArguments
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(autoSave.waitForExistence(timeout: 5))
        XCTAssertEqual(autoSave.value as? String, "0")
        app.buttons["Done"].tap()
    }

    @MainActor
    func testAutoSaveErrorShowsOverAnOpenSheet() {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.autoSaveErrorArguments
        app.launch()
        let library = app.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        app.buttons["Settings"].tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let error = app.alerts["A capture couldn't be added to Photos. It's still in your library."]
        XCTAssertFalse(error.exists, "Settings opens before the error")

        XCTAssertTrue(error.waitForExistence(timeout: 20))
        keepScreenshot(app, named: "Export 6 Error over Settings")
        error.buttons["OK"].tap()
        XCTAssertFalse(error.waitForExistence(timeout: 2), "Reported once")
        XCTAssertTrue(done.isHittable, "Settings is still open")
        done.tap()
    }

    /// In one window, the camera's alert closed the auto-save one before it could be read.
    @MainActor
    func testCameraErrorLeavesAnAutoSaveErrorUp() {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.autoSaveErrorArguments + [LaunchArgument.thenCameraError]
        app.launch()
        let autoSaveError = app.alerts["A capture couldn't be added to Photos. It's still in your library."]
        XCTAssertTrue(autoSaveError.waitForExistence(timeout: 30))
        // The camera error arrives 2 seconds later.
        let cameraError = app.alerts["The photo couldn't be taken. Try again."]
        XCTAssertFalse(autoSaveError.waitForNonExistence(timeout: 4))

        autoSaveError.buttons["OK"].tap()
        XCTAssertTrue(cameraError.waitForExistence(timeout: 5), "The camera error still shows")
        keepScreenshot(app, named: "Export 7 Camera error after auto-save error")
        cameraError.buttons["OK"].tap()
        XCTAssertTrue(cameraError.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "Each is reported once")
    }

    @MainActor
    private func turnOn(_ autoSave: XCUIElement) {
        XCTAssertTrue(autoSave.waitForExistence(timeout: 5))
        if autoSave.value as? String == "0" {
            autoSave.switches.firstMatch.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        let isOn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: autoSave)
        XCTAssertEqual(XCTWaiter.wait(for: [isOn], timeout: 5), .completed)
    }
}

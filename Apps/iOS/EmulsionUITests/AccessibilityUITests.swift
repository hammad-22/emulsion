import XCTest

/// Native audits don't replace a human VoiceOver walkthrough (MOV-140).
final class AccessibilityUITests: XCTestCase {
    @MainActor
    func testEmptyLibraryActionsAtLargestText() throws {
        let app = try XCUIApplication.launchEmptyLibrary(XCUIApplication.Presentation.largestText)
        XCTAssertFalse(app.buttons["Try Sample Photos"].exists)
        XCTAssertTrue(app.buttons["Import"].isHittable)
        try keepProof(app, named: "Empty library AX5")
        try app.audit([.textClipped, .sufficientElementDescription, .trait])
    }

    @MainActor
    func testCameraLabelsTraitsAndHitRegions() throws {
        let app = XCUIApplication()
        app.launchArguments = XCUIApplication.Presentation.largestText
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.viewfinder].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 5))
        try keepProof(app, named: "Camera AX5")
        // The audit reads the sideways-scrolling recipe strip as clipped text.
        let recipe = app.buttons["Recipe"]
        guard recipe.exists else {
            XCTAssertTrue(app.buttons["Everyday"].exists)
            return try app.audit([.sufficientElementDescription, .trait, .hitRegion])
        }
        try app.audit([.sufficientElementDescription, .trait, .hitRegion, .textClipped])
        recipe.tap()
        XCTAssertTrue(app.buttons["Everyday"].waitForExistence(timeout: 2))
        try keepProof(app, named: "Camera recipes AX5")
        try app.audit([.sufficientElementDescription, .trait, .hitRegion])
        recipe.tap()
    }

    /// Run with Reduce Transparency or Reduce Motion set on the simulator for those proofs.
    @MainActor
    func testWalkthroughKeepsSpokenElements() throws {
        let camera = XCUIApplication()
        camera.launch()
        XCTAssertTrue(camera.buttons["Take Photo"].waitForExistence(timeout: 10))
        sleep(1)
        try keepProof(camera, named: "Walkthrough 1 camera")
        camera.terminate()

        let app = try XCUIApplication.launchSampleLibrary()
        defer { app.removeSamples() }
        sleep(2)
        try keepProof(app, named: "Walkthrough 2 library")
        let ruler = try openAdjustments(app)
        XCTAssertEqual(ruler.value as? String, "0.0 EV")
        try keepProof(app, named: "Walkthrough 3 editor")
        try app.audit([.sufficientElementDescription, .trait, .hitRegion, .contrast])
        app.buttons["Looks"].tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForExistence(timeout: 5))
        sleep(1)
        try keepProof(app, named: "Walkthrough 4 looks")
    }

    @MainActor
    func testEditorAtLargestText() throws {
        let app = try XCUIApplication.launchSampleLibrary(XCUIApplication.Presentation.largestText)
        defer { app.removeSamples() }
        try keepProof(app, named: "Library AX5")
        try app.audit([.sufficientElementDescription, .trait, .textClipped])
        let ruler = try openAdjustments(app)
        XCTAssertTrue(ruler.isHittable)
        try keepProof(app, named: "Editor AX5")
        try app.audit([.sufficientElementDescription, .trait, .textClipped])
        app.buttons["Looks"].tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForExistence(timeout: 5))
        try keepProof(app, named: "Looks AX5")
        try app.audit([.sufficientElementDescription, .trait])
    }

    /// Whether the ruler's scale should mirror right to left is open (MOV-140).
    @MainActor
    func testRightToLeftWalkthrough() throws {
        let app = try XCUIApplication.launchSampleLibrary(XCUIApplication.Presentation.rightToLeft)
        defer { app.removeSamples() }
        try keepProof(app, named: "RTL library")
        let ruler = try openAdjustments(app)
        // The folded Duo's ruler is vertical.
        let end = ruler.frame.height > ruler.frame.width ? CGVector(dx: 0.7, dy: 0.4) : CGVector(dx: 0.3, dy: 0.7)
        let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7))
        start.press(forDuration: 0.05, thenDragTo: ruler.coordinate(withNormalizedOffset: end))
        let value = try XCTUnwrap(ruler.value as? String)
        XCTAssertNotEqual(value, "0.0 EV", "Dragging the ruler adjusts it right to left")
        try keepProof(app, named: "RTL editor")
        try app.audit([.sufficientElementDescription, .trait, .hitRegion])
        app.buttons["Looks"].tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForExistence(timeout: 5))
        try keepProof(app, named: "RTL looks")
    }

    @MainActor
    func testPausedCameraMessageIsReadable() throws {
        let app = launchCamera("in-use")
        let title = app.staticTexts["Camera in Use"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        // The material fades in over the frozen picture.
        sleep(2)
        try keepProof(app, named: "Camera paused")
        let viewfinder = app.descendants(matching: .any)[AccessibilityID.viewfinder]
        XCTAssertFalse(viewfinder.exists, "The covered viewfinder isn't offered to VoiceOver")
        for text in [title, app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Another app'")).firstMatch] {
            let contrast = try XCTUnwrap(text.screenshot().textContrast(in: CGRect(origin: .zero, size: text.frame.size)))
            XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(text.label) measures \(contrast):1")
            print("Measured contrast \(contrast):1 for \"\(text.label)\"")
        }
        // Unfolded, the Duo keeps the recipes and zoom beside the picture.
        let recipe = app.buttons["Recipe"]
        if recipe.exists {
            XCTAssertFalse(recipe.isEnabled, "Recipes would open behind the message")
            XCTAssertFalse(app.buttons["Wide, 1×"].exists, "The covered zoom isn't offered to VoiceOver")
        }
    }

    @MainActor
    func testCoolingNoteAtLargestText() throws {
        let app = launchCamera("critical", XCUIApplication.Presentation.largestText)
        let note = app.staticTexts["Preview slowed while iPhone cools"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        sleep(1)
        try keepProof(app, named: "Camera cooling AX5")
        XCTAssertLessThan(note.frame.height, app.frame.height / 8, "The note leaves the viewfinder its room")
        try app.audit(.sufficientElementDescription)
    }

    @MainActor
    func testDeniedCameraActionIsLargeEnoughToTap() throws {
        let app = launchCamera("denied")
        let settings = app.buttons["Open Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        try keepProof(app, named: "Camera denied")
        XCTAssertGreaterThanOrEqual(settings.frame.height, 44)
    }

    @MainActor
    func testQuickLooksNamesWrapBetweenWordsAtLargestText() throws {
        let app = try XCUIApplication.launchSampleLibrary(XCUIApplication.Presentation.largestText)
        defer { app.removeSamples() }
        app.openFirstPhoto()
        app.buttons["Quick Looks"].tap()
        let oneWord = app.staticTexts["Everyday"]
        XCTAssertTrue(oneWord.waitForExistence(timeout: 5))
        sleep(3)
        try keepProof(app, named: "Quick Looks AX5")
        XCTAssertLessThan(oneWord.frame.height, app.staticTexts["Warm Light"].frame.height * 0.75, "A single word stays on one line")
        app.buttons["Hide Quick Looks"].tap()
    }

    @MainActor
    func testLibrarySelectionAtLargestText() throws {
        let app = try XCUIApplication.launchSampleLibrary(XCUIApplication.Presentation.largestText)
        defer { app.removeSamples() }
        app.buttons["Select"].tap()
        app.photos.firstMatch.tap()
        XCTAssertTrue(app.photos.firstMatch.isSelected)
        sleep(1)
        try keepProof(app, named: "Library selecting AX5")
        try app.audit([.sufficientElementDescription, .trait, .textClipped])
        app.buttons["Done"].tap()
    }

    @MainActor
    private func launchCamera(_ scenario: String, _ presentation: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.cameraScenarioArguments(scenario) + presentation
        app.launch()
        return app
    }

    @MainActor
    private func openAdjustments(_ app: XCUIApplication) throws -> XCUIElement {
        app.openFirstPhoto()
        if app.buttons["Adjust"].exists { app.buttons["Adjust"].tap() }
        let ruler = app.otherElements.matching(identifier: AccessibilityID.adjustmentRuler).firstMatch
        XCTAssertTrue(ruler.waitForExistence(timeout: 5))
        XCTAssertEqual(ruler.label, "Exposure")
        return ruler
    }
}

import XCTest

/// The crop screen over the editor (MOV-236), in whichever layout the screen gets.
final class CropUITests: XCTestCase {
    private static let wholePhoto = "Original, 100% of the width, 100% of the height"

    @MainActor
    func testCropIsOneEditThatResetUndoes() throws {
        let app = try launchCrop()
        defer { app.removeSamples() }
        let stage = app.cropStage
        XCTAssertEqual(stage.value as? String, Self.wholePhoto)
        XCTAssertFalse(app.buttons["Reset Crop"].isEnabled)
        sleep(1)
        try keepProof(app, named: "Crop 1 whole")
        try app.audit([.sufficientElementDescription, .trait, .hitRegion])

        app.ruler("Straighten").scrub(bySteps: 5)
        XCTAssertNotEqual(app.ruler("Straighten").value as? String, "Level")
        keepScreenshot(app, named: "Crop 2 straightened")
        app.buttons["Rotate"].firstMatch.tap()
        XCTAssertTrue((stage.value as? String)?.contains("turned 90 degrees") == true, "\(stage.value ?? "")")
        app.buttons["Flip"].firstMatch.tap()
        XCTAssertTrue((stage.value as? String)?.contains("flipped") == true, "\(stage.value ?? "")")
        chooseShape("Square", in: app)
        XCTAssertTrue((stage.value as? String)?.hasPrefix("Square") == true)
        sleep(1)
        keepScreenshot(app, named: "Crop 3 square")

        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Compare"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.canResetEdits, "a crop is an edit")
        sleep(2)
        keepScreenshot(app, named: "Crop 5 editor")
        app.resetEdits()
        XCTAssertFalse(app.canResetEdits)
        sleep(2)
        keepScreenshot(app, named: "Crop 6 reset")
        app.buttons["Crop"].firstMatch.tap()
        XCTAssertTrue(stage.waitForExistence(timeout: 10))
        XCTAssertEqual(stage.value as? String, Self.wholePhoto)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Compare"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.canResetEdits, "Done without a change is no edit")
    }

    @MainActor
    func testPinchAndDragMoveThePhoto() throws {
        let app = try launchCrop()
        defer { app.removeSamples() }
        let stage = app.cropStage
        guard stage.frame.maxX > app.frame.midX else {
            app.buttons["Cancel"].firstMatch.tap()
            throw XCTSkip("XCTest aims a pinch at the wrong half of a half-open Duo; pinch by hand.")
        }
        stage.pinch(withScale: 2, velocity: 2)
        let enlarged = stage.value as? String
        XCTAssertNotEqual(enlarged, Self.wholePhoto, "a pinch enlarges the photo")
        let middle = stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: -60, dy: 0)))
        XCTAssertNotEqual(stage.value as? String, enlarged, "a drag moves it")
        XCTAssertTrue((stage.value as? String)?.contains("across") == true, "\(stage.value ?? "")")
        sleep(1)
        keepScreenshot(app, named: "Crop 4 enlarged")
        app.buttons["Cancel"].firstMatch.tap()
    }

    @MainActor
    func testCornersCropAndCancelKeepsThePhoto() throws {
        let app = try launchCrop()
        defer { app.removeSamples() }
        let stage = app.cropStage
        chooseShape("Free", in: app)
        sleep(1)
        // A sample is 3:2, so the crop fills the stage's width or height inside its 28 pt margin.
        let corner = stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(stage.wholeCropCorner)
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: -60, dy: -80)))
        XCTAssertFalse((stage.value as? String)?.contains("100%") == true, "\(stage.value ?? "")")
        sleep(1)
        keepScreenshot(app, named: "Crop 7 free")
        XCTAssertTrue(app.buttons["Reset Crop"].isEnabled)
        let cropped = stage.value as? String
        let wasLandscape = app.frame.width > app.frame.height
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        // A Duo, the device with two screens, keeps its layout when it is turned.
        if XCUIScreen.screens.count == 1 {
            XCTAssertNotEqual(app.frame.width > app.frame.height, wasLandscape, "the app turned")
        }
        keepScreenshot(app, named: "Crop 8 turned")
        XCTAssertEqual(stage.value as? String, cropped, "turning the phone keeps the crop")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Compare"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.canResetEdits, "Cancel is no edit")
    }

    @MainActor
    func testLargestText() throws {
        let app = try launchCrop(XCUIApplication.Presentation.largestText)
        defer { app.removeSamples() }
        sleep(1)
        try keepProof(app, named: "Crop AX5")
        for name in ["Rotate", "Flip", "Shape"] { XCTAssertTrue(app.buttons[name].firstMatch.exists, name) }
        XCTAssertTrue(app.ruler("Straighten").isHittable)
        XCTAssertGreaterThan(app.cropStage.frame.height, 200, "the photo keeps its room")
        try app.audit([.sufficientElementDescription, .trait, .textClipped])
        app.buttons["Cancel"].firstMatch.tap()
    }

    @MainActor
    private func launchCrop(_ presentation: [String] = []) throws -> XCUIApplication {
        let app = try XCUIApplication.launchSampleLibrary(presentation)
        app.openFirstPhoto()
        app.buttons["Crop"].firstMatch.tap()
        XCTAssertTrue(app.cropStage.waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func chooseShape(_ name: String, in app: XCUIApplication) {
        app.buttons["Shape"].firstMatch.tap()
        let option = app.buttons[name].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        XCTAssertTrue(option.waitForNonExistence(timeout: 5))
    }
}

extension XCUIApplication {
    fileprivate var cropStage: XCUIElement { descendants(matching: .any)[AccessibilityID.cropStage].firstMatch }
}

extension XCUIElement {
    /// From the middle of the stage to the bottom right corner of a whole 3:2 sample's crop.
    fileprivate var wholeCropCorner: CGVector {
        let margin: CGFloat = 28
        let width = min(frame.width - 2 * margin, (frame.height - 2 * margin) * 3 / 2)
        return CGVector(dx: width / 2, dy: width / 3)
    }
}

import XCTest

final class CameraUITests: XCTestCase {
    @MainActor
    func testCompactViewfinderReachesTheLeftEdge() throws {
        let app = XCUIApplication()
        app.launch()
        let viewfinder = app.descendants(matching: .any)[AccessibilityID.viewfinder]
        let shutter = app.buttons["Take Photo"]
        XCTAssertTrue(viewfinder.waitForExistence(timeout: 10))
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        guard shutter.frame.minY >= viewfinder.frame.maxY else { throw XCTSkip("The compact camera uses its capture row below the image.") }

        XCTAssertEqual(viewfinder.frame.minX, app.frame.minX, accuracy: 1)
        XCTAssertEqual(viewfinder.frame.midX, shutter.frame.midX, accuracy: 1)
        XCTAssertEqual(viewfinder.frame.width / viewfinder.frame.height, 3.0 / 4, accuracy: 0.01)
        keepScreenshot(app, named: "Camera viewfinder across the compact canvas")
    }

    @MainActor
    func testLandscapeRailFitsWithoutScrolling() throws {
        let app = XCUIApplication()
        app.launch()
        let shutter = app.buttons["Take Photo"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }

        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
            XCUIDevice.shared.orientation = orientation
            sleep(1)
            guard app.frame.width >= app.frame.height * 2 else { throw XCTSkip("Only a phone in landscape is this short.") }
            XCTAssertEqual(app.scrollViews.containing(.button, identifier: "Take Photo").count, 0, "The rail scrolls when it doesn't fit")
            for name in ["Library", "Recipe", "Take Photo", "Flash"] {
                XCTAssertTrue(app.frame.contains(app.buttons[name].firstMatch.frame), "\(name) is cut off")
            }
            XCTAssertGreaterThanOrEqual(
                app.descendants(matching: .any)[AccessibilityID.viewfinder].firstMatch.frame.minY,
                app.staticTexts["Aperture"].firstMatch.frame.maxY)
            keepScreenshot(app, named: "Camera landscape \(orientation.rawValue)")
        }
    }

    @MainActor
    func testExposureReadoutsOpenIndividualControls() {
        let app = XCUIApplication()
        app.launch()

        let shutter = app.buttons["Shutter Speed"]
        guard shutter.waitForExistence(timeout: 5) else { return XCTFail("Shutter Speed is visible on the camera") }
        let iso = app.buttons["ISO"]
        XCTAssertEqual(shutter.value as? String, "Auto")
        XCTAssertEqual(iso.value as? String, "Auto")
        XCTAssertTrue(app.staticTexts["Aperture"].exists)
        XCTAssertFalse(app.buttons["Aperture"].exists, "A fixed aperture is a readout")

        let viewfinder = app.descendants(matching: .any)[AccessibilityID.viewfinder]
        XCTAssertTrue(viewfinder.waitForExistence(timeout: 5))
        let originalFrame = viewfinder.frame
        let captureButton = app.buttons["Take Photo"]
        XCTAssertTrue(captureButton.waitForExistence(timeout: 5))
        XCTAssertTrue(originalFrame.intersection(captureButton.frame).isEmpty)

        let wideLens = app.buttons["Wide, 1×"]
        let ultraWideLens = app.buttons["Ultra Wide, 0.5×"]
        XCTAssertTrue(wideLens.waitForExistence(timeout: 5))
        let zoomIsVertical = abs(wideLens.frame.midY - ultraWideLens.frame.midY) > abs(wideLens.frame.midX - ultraWideLens.frame.midX)
        let isFoldedVertical = zoomIsVertical && captureButton.frame.minY >= originalFrame.maxY
        let stop: CGFloat = isFoldedVertical ? 14 : 28

        let shutterCenter = shutter.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        shutterCenter.press(
            forDuration: 0.05,
            thenDragTo: shutterCenter.withOffset(zoomIsVertical ? CGVector(dx: 0, dy: -2 * stop) : CGVector(dx: -2 * stop, dy: 0)))
        XCTAssertEqual(shutter.value as? String, "1/125")
        XCTAssertEqual(iso.value as? String, "100")
        XCTAssertFalse(app.buttons["Done"].exists)
        let scale = app.descendants(matching: .any)[AccessibilityID.exposureScale]
        XCTAssertTrue(scale.waitForExistence(timeout: 5))
        XCTAssertFalse(captureButton.exists)
        XCTAssertFalse(app.buttons["Library"].exists)
        XCTAssertFalse(app.buttons["Recipe"].exists)
        XCTAssertEqual(viewfinder.frame, originalFrame)
        XCTAssertTrue(scale.frame.intersection(viewfinder.frame).isEmpty)
        if zoomIsVertical && !isFoldedVertical {
            XCTAssertGreaterThan(scale.frame.height, scale.frame.width)
            XCTAssertEqual(shutter.frame.midX, iso.frame.midX, accuracy: 1)
            XCTAssertLessThan(shutter.frame.midY, iso.frame.midY)
        }
        if app.frame.height >= app.frame.width * 2 {
            XCTAssertGreaterThanOrEqual(scale.frame.minY, originalFrame.maxY)
            XCTAssertEqual(viewfinder.frame.width, app.frame.width, accuracy: 1)
        }

        iso.tap()
        let scaleCenter = scale.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        scaleCenter.press(
            forDuration: 0.05, thenDragTo: scaleCenter.withOffset(zoomIsVertical ? CGVector(dx: 0, dy: -stop) : CGVector(dx: -stop, dy: 0)))
        XCTAssertEqual(iso.value as? String, "140")
        XCTAssertEqual(shutter.value as? String, "1/125")
        app.buttons["Auto Exposure"].tap()
        XCTAssertEqual(shutter.value as? String, "Auto")
        XCTAssertEqual(iso.value as? String, "Auto")
        expect(scale, toHaveValue: "Auto, 100")
        iso.tap()
        XCTAssertFalse(app.buttons["Auto Exposure"].exists)
        XCTAssertTrue(captureButton.waitForExistence(timeout: 5))

        let recipe = app.buttons["Recipe"]
        if recipe.exists {
            recipe.tap()
            let everyday = app.buttons["Everyday"]
            let warmLight = app.buttons["Warm Light"]
            XCTAssertTrue(warmLight.waitForExistence(timeout: 5))
            let isVertical = abs(everyday.frame.midY - warmLight.frame.midY) > abs(everyday.frame.midX - warmLight.frame.midX)
            XCTAssertEqual(isVertical, isFoldedVertical)
            XCTAssertEqual(viewfinder.frame, originalFrame)
        }
    }

    @MainActor
    func testZoomCanBeDraggedBetweenLenses() {
        let app = XCUIApplication()
        app.launch()
        let wide = app.buttons["Wide, 1×"]
        let ultraWide = app.buttons["Ultra Wide, 0.5×"]
        guard wide.waitForExistence(timeout: 5), ultraWide.waitForExistence(timeout: 5) else {
            return XCTFail("The zoom control shows the camera lenses")
        }
        let center = CGVector(dx: 0.5, dy: 0.5)
        wide.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.05, thenDragTo: ultraWide.coordinate(withNormalizedOffset: center))
        XCTAssertTrue(ultraWide.isSelected)
        wide.tap()
        XCTAssertTrue(wide.isSelected)
    }

    @MainActor
    func testFlashCyclesThroughAvailableModes() {
        let app = XCUIApplication()
        app.launch()
        let flash = app.buttons["Flash"]
        guard flash.waitForExistence(timeout: 5) else { return XCTFail("Flash is visible on the camera") }
        let resolution = app.buttons["Resolution"]
        let initiallyStandard = resolution.value as? String == "12 MP"
        if initiallyStandard { resolution.tap() }
        XCTAssertEqual(resolution.value as? String, "48 MP")
        XCTAssertEqual(flash.value as? String, "Off")

        flash.tap()
        XCTAssertEqual(flash.value as? String, "On")
        XCTAssertEqual(resolution.value as? String, "12 MP")
        XCTAssertFalse(resolution.isEnabled)
        flash.tap()
        XCTAssertEqual(flash.value as? String, "Auto")
        XCTAssertEqual(resolution.value as? String, "48 MP")
        flash.tap()
        XCTAssertEqual(flash.value as? String, "Off")
        if initiallyStandard { resolution.tap() }
    }

    @MainActor
    func testCaptureAppearsInLibrary() throws {
        let app = XCUIApplication()
        app.launch()

        let viewfinder = app.descendants(matching: .any)[AccessibilityID.viewfinder]
        XCTAssertTrue(viewfinder.waitForExistence(timeout: 10))
        let aperture = app.staticTexts["Aperture"].firstMatch
        XCTAssertTrue(aperture.waitForExistence(timeout: 5))
        // Unfolded, the app can report a portrait frame while its window is landscape.
        if app.frame.height > app.frame.width, !app.expectsExpandedCanvas {
            XCTAssertEqual(viewfinder.frame.width / viewfinder.frame.height, 3.0 / 4, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(viewfinder.frame.minY, aperture.frame.maxY)
            XCTAssertGreaterThanOrEqual(app.buttons["Take Photo"].frame.minY, viewfinder.frame.maxY)
            if app.frame.height >= app.frame.width * 2 {
                XCTAssertEqual(viewfinder.frame.width, app.frame.width, accuracy: 1)
            }
        }
        let library = app.buttons["Library"]
        let photos = app.photos
        let photosBefore = try countPhotos(app, library: library, photos: photos)
        XCTAssertTrue(viewfinder.waitForExistence(timeout: 5))
        sleep(1)
        keepScreenshot(app, named: "Camera 1 Viewfinder")

        let ultraWide = app.buttons["Ultra Wide, 0.5×"]
        XCTAssertTrue(ultraWide.waitForExistence(timeout: 5))
        ultraWide.tap()
        XCTAssertTrue(ultraWide.isSelected)
        XCTAssertFalse(app.buttons["Resolution"].isEnabled, "the stand-in ultra wide has no 48 MP")
        sleep(1)
        keepScreenshot(app, named: "Camera 2 Ultra Wide")
        app.buttons["Wide, 1×"].tap()

        // On the expanded canvas the strip is always shown, and Recipe only names the selection.
        let recipe = app.descendants(matching: .any)["Recipe"].firstMatch
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        let revealsStrip = !app.expectsExpandedCanvas
        XCTAssertEqual(app.buttons["Recipe"].exists, revealsStrip, "Recipe toggle in \(app.frame.size)")
        let warm = app.buttons["Warm Light"]
        if revealsStrip {
            let frameBeforeRecipes = viewfinder.frame
            recipe.tap()
            XCTAssertTrue(warm.waitForExistence(timeout: 2))
            XCTAssertEqual(viewfinder.frame, frameBeforeRecipes, "Opening filters keeps the preview still")
            XCTAssertFalse(app.buttons["Wide, 1×"].exists, "Opening filters replaces the zoom buttons")
        } else {
            XCTAssertTrue(warm.waitForExistence(timeout: 5), "The expanded canvas shows the recipes without a toggle")
            XCTAssertTrue(app.buttons["Wide, 1×"].exists, "The zoom buttons stay beside the recipes")
            XCTAssertTrue(viewfinder.frame.intersection(warm.frame).isEmpty, "The recipes sit beside the preview")
        }
        if recipe.value as? String != "Everyday" { app.buttons["Everyday"].tap() }
        XCTAssertTrue(app.buttons["Everyday"].isSelected)
        sleep(1)
        keepScreenshot(app, named: "Camera 2a Recipe strip")
        warm.tap()
        XCTAssertTrue(warm.isSelected)
        XCTAssertEqual(recipe.value as? String, "Warm Light")
        sleep(1)
        keepScreenshot(app, named: "Camera 2b Warm Light")
        let focusPoint = viewfinder.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4))
        if revealsStrip {
            focusPoint.tap()
            XCTAssertTrue(app.buttons["Wide, 1×"].waitForExistence(timeout: 2))
            XCTAssertFalse(warm.exists)
            XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.focusReticle].exists)
        }
        focusPoint.tap()
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.focusReticle].waitForExistence(timeout: 1))
        keepScreenshot(app, named: "Camera 3 Focus")

        app.buttons["Take Photo"].tap()
        sleep(2)
        keepScreenshot(app, named: "Camera 4 Captured")

        library.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(photos.count, photosBefore + 1, "the capture is in the library")
        sleep(1)
        keepScreenshot(app, named: "Camera 5 Library")

        // Leaves the library as it was for the next test.
        deleteNewestPhoto(app)
        app.buttons["Camera"].tap()
        XCTAssertTrue(viewfinder.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Take Photo"].isEnabled, "the camera runs again")
        XCTAssertEqual(recipe.value as? String, "Warm Light", "the recipe is kept")

        if revealsStrip {
            recipe.tap()
        } else {
            XCTAssertTrue(warm.waitForExistence(timeout: 5))
            XCTAssertTrue(warm.isSelected, "the strip still marks the kept recipe")
        }
        app.buttons["Everyday"].tap()
        XCTAssertEqual(recipe.value as? String, "Everyday")
    }

    @MainActor
    func testShutterStaysFreeWhilePhotosAreSaving() {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.cameraScenarioArguments("slow-photos")
        app.launch()
        let shutter = app.buttons["Take Photo"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 10)
        let library = app.buttons["Library"]

        shutter.tap()
        shutter.tap()
        shutter.tap()
        let savingSeveral = NSPredicate(format: "value IN {'Saving 2', 'Saving 3'}")
        expectation(for: savingSeveral, evaluatedWith: library)
        waitForExpectations(timeout: 3)
        keepScreenshot(app, named: "Camera 9 Saving")

        expect(library, toHaveValue: "", timeout: 15)
        XCTAssertTrue(shutter.isEnabled)
        keepScreenshot(app, named: "Camera 9 Saved")
    }

    @MainActor
    func testPhotoThatFailsBehindTheLibraryIsReportedOnReturn() {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.cameraScenarioArguments("failing-photos")
        app.launch()
        let shutter = app.buttons["Take Photo"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 10)

        shutter.tap()
        app.buttons["Library"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        sleep(8)
        XCTAssertTrue(app.navigationBars["Library"].exists, "The library stays open")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["Camera"].tap()

        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        keepScreenshot(app, named: "Camera 9 Failed photo")
        app.alerts.buttons.firstMatch.tap()
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: shutter)
        waitForExpectations(timeout: 10)
    }

    @MainActor
    func testInterruptionPausesTheCamera() {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.cameraScenarioArguments("in-use")
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.cameraPaused].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Camera in Use"].exists, "VoiceOver can read why")
        XCTAssertFalse(app.buttons["Take Photo"].isEnabled)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        keepScreenshot(app, named: "Camera 6 Paused")
    }

    @MainActor
    func testFailedCameraCanBeRetried() {
        checkFailedCameraCanBeRetried(scenario: "failed")
    }

    @MainActor
    func testCameraThatStartsSlowlyThenFailsCanBeRetried() {
        checkFailedCameraCanBeRetried(scenario: "slow-failed")
    }

    @MainActor
    private func checkFailedCameraCanBeRetried(scenario: String) {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.cameraScenarioArguments(scenario)
        app.launch()

        let retry = app.buttons["Try Again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        keepScreenshot(app, named: "Camera 7 Failed")
        retry.tap()

        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.viewfinder].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Take Photo"].isEnabled)
    }

    @MainActor
    func testSwitchCameraFacesTheViewerAndBack() {
        let app = XCUIApplication()
        app.launch()
        let switchCamera = app.buttons["Switch Camera"]
        guard switchCamera.waitForExistence(timeout: 10) else { return XCTFail("Switch Camera is visible on the camera") }
        let viewfinder = app.descendants(matching: .any)[AccessibilityID.viewfinder]
        let originalFrame = viewfinder.frame
        XCTAssertEqual(switchCamera.value as? String, "Facing away")
        keepScreenshot(app, named: "Camera 8 Facing away")

        switchCamera.tap()
        expect(switchCamera, toHaveValue: "Facing you")
        XCTAssertFalse(app.buttons["Wide, 1×"].exists, "the front camera has one lens")
        XCTAssertEqual(viewfinder.frame, originalFrame)
        XCTAssertTrue(app.buttons["Take Photo"].isEnabled)
        sleep(1)
        keepScreenshot(app, named: "Camera 9 Facing you")

        switchCamera.tap()
        expect(switchCamera, toHaveValue: "Facing away")
        XCTAssertTrue(app.buttons["Wide, 1×"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSwitchCameraNeverCoversAZoomStop() {
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityM"] {
            let app = XCUIApplication()
            app.launchArguments =
                LaunchArgument.cameraScenarioArguments("native-zoom") + ["-UIPreferredContentSizeCategoryName", size]
            app.launch()
            let last = app.buttons["Telephoto, 8×"]
            guard last.waitForExistence(timeout: 10) else { return XCTFail("The fifth zoom stop is offered at \(size)") }
            XCTAssertTrue(last.frame.intersection(app.buttons["Switch Camera"].frame).isEmpty, size)
            XCTAssertTrue(app.buttons["Switch Camera"].isHittable, size)
            keepScreenshot(app, named: "Camera 12 Five zoom stops \(size)")
        }
    }

    /// Both are ultra wide, so the lens alone doesn't say that the camera changed.
    @MainActor
    func testSwitchingCameraClosesAnOpenExposureScale() {
        let app = XCUIApplication()
        app.launch()
        let ultraWide = app.buttons["Ultra Wide, 0.5×"]
        guard ultraWide.waitForExistence(timeout: 10) else { return XCTFail("The rear ultra-wide lens is offered") }
        ultraWide.tap()
        app.buttons["ISO"].tap()
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.exposureScale].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Take Photo"].exists)

        app.buttons["Switch Camera"].tap()

        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 5), "the shutter is back")
    }

    @MainActor
    func testRearCameraTurnedTowardTheViewerIsMirrored() {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.cameraScenarioArguments("turned-around")
        app.launch()
        let switchCamera = app.buttons["Switch Camera"]
        guard switchCamera.waitForExistence(timeout: 10) else { return XCTFail("Switch Camera is visible on the camera") }

        expect(switchCamera, toHaveValue: "Facing you")
        XCTAssertTrue(app.buttons["Wide, 1×"].exists, "the rear lenses stay")
        let viewfinder = app.descendants(matching: .any)[AccessibilityID.viewfinder]
        viewfinder.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        let reticle = app.descendants(matching: .any)[AccessibilityID.focusReticle]
        XCTAssertTrue(reticle.waitForExistence(timeout: 1))
        XCTAssertLessThan(reticle.frame.midX, viewfinder.frame.midX, "the reticle is where the finger was")
        keepScreenshot(app, named: "Camera 10 Rear camera turned toward the viewer")
    }

    @MainActor
    func testOuterDisplayPreviewCapturesAndTurnsOff() throws {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.cameraScenarioArguments("outer-display")
        app.launch()
        let shutter = app.buttons[AccessibilityID.outerDisplayShutter]
        guard shutter.waitForExistence(timeout: 10) else { return XCTFail("The outer-display preview has a shutter") }
        let toggle = app.buttons["Outer Display Preview"]
        XCTAssertEqual(toggle.value as? String, "On")
        sleep(1)
        keepScreenshot(app, named: "Camera 11 Outer display preview")

        shutter.tap()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: shutter)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        app.buttons["Library"].tap()
        XCTAssertTrue(app.photos.firstMatch.waitForExistence(timeout: 5), "the outer shutter's photo is in the library")
        deleteNewestPhoto(app)
        app.buttons["Camera"].tap()

        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertFalse(shutter.exists)
        XCTAssertEqual(toggle.value as? String, "Off")
        toggle.tap()
        XCTAssertTrue(shutter.waitForExistence(timeout: 2))
    }

    @MainActor
    private func countPhotos(_ app: XCUIApplication, library: XCUIElement, photos: XCUIElementQuery) throws -> Int {
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        let count = photos.count
        app.buttons["Camera"].tap()
        return count
    }
}

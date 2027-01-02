import XCTest

final class LibraryToEditorUITests: XCTestCase {
    @MainActor
    func testOpenedPhotoZoomsAndReturnsToFit() throws {
        let app = try launchSampleLibrary()
        defer { removeSamples(app) }
        app.photos.firstMatch.tap()

        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Edited photo' OR label == 'Selected photo'"))
            .firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        XCTAssertEqual(photo.value as? String, "100%")
        photo.pinch(withScale: 2, velocity: 2)
        let zoom = try XCTUnwrap(photo.value as? String)
        XCTAssertGreaterThan(try XCTUnwrap(Int(zoom.dropLast())), 100)
        keepScreenshot(app, named: "Photo zoomed")
        photo.doubleTap()
        expect(photo, toHaveValue: "100%", timeout: 3)
    }

    @MainActor
    func testVerticalDragSelectsPhotosAcrossRows() throws {
        let app = try XCUIApplication.launchSampleLibrary([LaunchArgument.sampleGrid])
        defer { removeSamples(app) }
        let first = app.photos.firstMatch
        XCTAssertTrue(app.staticTexts["21 photos"].waitForExistence(timeout: 10))
        let nextRow = try XCTUnwrap((1..<9).first { app.photos.element(boundBy: $0).frame.midY > first.frame.midY })
        let last = app.photos.element(boundBy: nextRow)

        app.buttons["Select"].tap()
        first.press(forDuration: 0.05, thenDragTo: last)
        XCTAssertTrue(app.navigationBars["\(nextRow + 1) Selected"].waitForExistence(timeout: 3))
        for index in 0...nextRow { XCTAssertTrue(app.photos.element(boundBy: index).isSelected) }
        keepScreenshot(app, named: "Photos selected by dragging down")

        let grid = app.scrollViews.firstMatch
        let viewport = grid.frame
        let screen = app.frame
        let topLeft = app.coordinate(withNormalizedOffset: .zero)
        let firstY = first.frame.minY
        let bottom = topLeft.withOffset(CGVector(dx: first.frame.midX - screen.minX, dy: viewport.maxY - screen.minY - 44))
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .default, thenHoldForDuration: 1)
        XCTAssertLessThan(first.frame.minY, firstY, "Dragging to the edge follows the selection into later rows")
        app.buttons["Done"].tap()
        for _ in 0..<4 where first.frame.minY < firstY { grid.swipeDown() }
    }

    @MainActor
    func testContactSheetNumbersFramesSelectsAcrossThemAndSurvivesRelaunch() throws {
        let app = try launchSampleLibrary()
        let toggle = app.buttons["Contact Sheet"]
        defer {
            if toggle.value as? String == "1" { toggle.tap() }
            removeSamples(app)
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()

        let header = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Everyday · 3 frames'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5), "The samples are one roll, named by its look")
        XCTAssertEqual((0..<3).map { app.photos.element(boundBy: $0).value as? String }, ["Frame 1", "Frame 2", "Frame 3"])
        sleep(2)
        keepScreenshot(app, named: "Contact sheet")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion, .textClipped])

        app.buttons["Select"].tap()
        app.photos.firstMatch.press(forDuration: 0.05, thenDragTo: app.photos.element(boundBy: 2))
        XCTAssertTrue(app.navigationBars["3 Selected"].waitForExistence(timeout: 3), "A drag selects frames in roll order")
        app.buttons["Done"].tap()

        app.terminate()
        app.launch()
        XCTAssertTrue(header.waitForExistence(timeout: 10), "The library reopens as it was left")
        app.openFirstPhoto()
        app.buttons["BackButton"].tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5))
    }

    /// The editor is always dark; the library behind it keeps the system's appearance (MOV-242).
    @MainActor
    func testLibraryKeepsItsAppearanceAfterTheEditor() throws {
        let appearance = XCUIDevice.shared.appearance
        XCUIDevice.shared.appearance = .light
        defer { XCUIDevice.shared.appearance = appearance }
        try launchSampleLibrary().terminate()
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.cameraScenarioArguments("in-use")
        app.launch()
        let library = app.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        let bar = app.navigationBars["Library"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        defer { removeSamples(app) }
        sleep(1)
        XCTAssertGreaterThan(try XCTUnwrap(bar.screenshot().averageBrightness), 0.5, "The library opens light")

        app.openFirstPhoto()
        keepScreenshot(app, named: "Appearance 1 Editor")
        app.buttons["BackButton"].tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        _ = app.buttons["Settings"].waitForExistence(timeout: 5)
        sleep(1)
        keepScreenshot(app, named: "Appearance 2 Library after the editor")
        XCTAssertGreaterThan(try XCTUnwrap(bar.screenshot().averageBrightness), 0.5, "The library is light again")

        XCUIDevice.shared.appearance = .dark
        sleep(2)
        XCTAssertLessThan(try XCTUnwrap(bar.screenshot().averageBrightness), 0.5, "The open library follows the system to dark")
        XCUIDevice.shared.appearance = .light
        sleep(2)
        XCTAssertGreaterThan(try XCTUnwrap(bar.screenshot().averageBrightness), 0.5, "The open library follows the system to light")

        app.buttons["Camera"].tap()
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertGreaterThan(try XCTUnwrap(bar.screenshot().averageBrightness), 0.5, "The library reopens light")
    }

    @MainActor
    func testAcknowledgmentsOpenFromSettings() throws {
        let app = try XCUIApplication.launchEmptyLibrary()
        app.buttons["Settings"].tap()
        keepScreenshot(app, named: "Settings with Acknowledgments")
        let acknowledgments = app.buttons["Acknowledgments"]
        for _ in 0..<4 where !(acknowledgments.exists && acknowledgments.isHittable) { app.windows.firstMatch.swipeUp() }
        acknowledgments.tap()
        XCTAssertTrue(app.navigationBars["Acknowledgments"].waitForExistence(timeout: 5))
        let license = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Copyright (c) 2014 David Hoskins'")).firstMatch
        XCTAssertTrue(license.exists)
        keepScreenshot(app, named: "Acknowledgments")
        // Without `.textClipped`: it flags license text that scrolls past the screen (MOV-136).
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
    }

    @MainActor
    func testImportOffersPhotosAndFiles() throws {
        let app = try XCUIApplication.launchEmptyLibrary()
        app.buttons["Import"].tap()
        XCTAssertTrue(app.buttons["Photos"].waitForExistence(timeout: 5))
        app.buttons["Files"].tap()
        XCTAssertTrue(app.buttons["Browse"].firstMatch.waitForExistence(timeout: 15), "The system file browser opens")
    }

    @MainActor
    func testSlowImportShowsItsCountAndWhatFailed() throws {
        let app = try launchSlowImport()
        defer { removeSamples(app) }
        XCTAssertTrue(app.progressIndicators["Importing 1 of 3"].waitForExistence(timeout: 5))
        keepScreenshot(app, named: "Import 1 Progress over the empty library")
        try app.audit([.sufficientElementDescription, .trait, .hitRegion, .textClipped])
        XCTAssertTrue(app.progressIndicators["Importing 3 of 3"].waitForExistence(timeout: 20))
        keepScreenshot(app, named: "Import 2 Progress over photos")

        let alert = app.alerts["Couldn't import"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        XCTAssertTrue(alert.staticTexts.element(matching: NSPredicate(format: "label BEGINSWITH '1 of 3 photos'")).exists)
        keepScreenshot(app, named: "Import 3 Failure")
        alert.buttons["OK"].tap()
        XCTAssertEqual(app.photos.count, 2)
        XCTAssertFalse(app.buttons["Cancel"].exists)
    }

    @MainActor
    func testCancelingAnImportKeepsWhatIsInTheLibrary() throws {
        let app = try launchSlowImport()
        defer { removeSamples(app) }
        XCTAssertTrue(app.photos.firstMatch.waitForExistence(timeout: 20))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForNonExistence(timeout: 3))
        // Past the time the third photo would have arrived.
        sleep(10)
        XCTAssertEqual(app.photos.count, 1)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    @MainActor
    private func launchSlowImport() throws -> XCUIApplication {
        let app = try XCUIApplication.launchEmptyLibrary()
        app.terminate()
        app.launchArguments.append(LaunchArgument.slowImport)
        app.launch()
        return app
    }

    @MainActor
    func testEmptyLibraryContrast() throws {
        let app = try XCUIApplication.launchEmptyLibrary()
        let label = app.buttons["Import"].staticTexts["Import"]
        let frame = label.frame
        let pixels = label.screenshot()
        let bounds = CGRect(origin: .zero, size: pixels.image.size)
        // The text frame spans the capsule. A central square half its height excludes the plus and the glass edges.
        let side = bounds.height / 2
        let text = bounds.insetBy(dx: (bounds.width - side) / 2, dy: (bounds.height - side) / 2)
        let contrast = try XCTUnwrap(pixels.textContrast(in: text), "No pixels for Import")
        let required = XCUIScreenshot.enhancedTextContrast
        XCTAssertGreaterThanOrEqual(contrast, required, "Import measures \(contrast):1")
        print("Measured contrast \(contrast):1 (needs \(required):1) for Import at \(frame), sample \(text)")

        guard !XCUIApplication.isFoldedDuo else {
            print("Measured Import only. The system contrast audit is unreliable on folded Duo (MOV-140).")
            return
        }
        // iOS 27 flags the label even at 19:1 (MOV-202). Keep findings for every other element.
        try app.performAccessibilityAudit(for: .contrast) { issue in
            guard contrast >= required, let element = issue.element, element.elementType == .staticText,
                element.label == "Import", element.frame == frame
            else { return false }
            print("Ignored \(issue.compactDescription) for Import at \(frame), measured \(contrast):1")
            return true
        }
    }

    @MainActor
    func testEmptyLibraryTextScalingAndLabels() throws {
        let app = try XCUIApplication.launchEmptyLibrary()
        try app.performAccessibilityAudit(for: [.textClipped, .dynamicType, .sufficientElementDescription, .trait, .hitRegion])
        app.windows.firstMatch.swipeUp()
        app.windows.firstMatch.swipeUp()
        keepScreenshot(app, named: "Empty library accessibility")
        try app.performAccessibilityAudit(for: [.textClipped, .dynamicType, .sufficientElementDescription, .trait])
    }

    @MainActor
    func testLibraryEditorLooksLabelsTraitsAndHitRegions() throws {
        let app = try launchSampleLibrary()
        defer { removeSamples(app) }
        keepScreenshot(app, named: "Library accessibility")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        app.openFirstPhoto()
        let ruler = app.showAdjustments()
        XCTAssertEqual(ruler.value as? String, "0.0 EV")
        keepScreenshot(app, named: "Editor accessibility")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        app.buttons["Looks"].tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForExistence(timeout: 5))
        keepScreenshot(app, named: "Looks accessibility")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
    }

    @MainActor
    func testAppliedLookHasSelectedTrait() throws {
        let app = try launchSampleLibrary()
        defer { removeSamples(app) }
        app.openFirstPhoto()
        app.buttons["Looks"].tap()
        let look = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Warm Light'")).firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 5))
        look.tap()
        app.buttons["Looks"].tap()
        XCTAssertTrue(look.waitForExistence(timeout: 5))
        XCTAssertTrue(look.isSelected, "The applied look exposes selection to assistive technology")
        keepScreenshot(app, named: "Applied look accessibility")
    }

    @MainActor
    func testLocationIsIncludedOnlyAfterTurningItOn() throws {
        let app = try launchSampleLibrary()
        defer { removeSamples(app) }
        app.openFirstPhoto()
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Edited photo' OR label == 'Selected photo'"))
        XCTAssertTrue(photo.firstMatch.waitForExistence(timeout: 30))
        let location = app.buttons["Include Location"]

        app.buttons["More"].tap()
        XCTAssertTrue(location.waitForExistence(timeout: 5))
        XCTAssertFalse(location.isSelected, "Location is off until the user turns it on")
        keepScreenshot(app, named: "Include Location off")
        location.tap()

        app.buttons["More"].tap()
        XCTAssertTrue(location.waitForExistence(timeout: 5))
        XCTAssertTrue(location.isSelected)
        keepScreenshot(app, named: "Include Location on")
        location.tap()
    }

    @MainActor
    func testAdjustmentGroupValueAndHitRegions() throws {
        let app = try launchSampleLibrary()
        defer { removeSamples(app) }
        app.openFirstPhoto()
        let exposure = app.showAdjustments()
        XCTAssertEqual(app.adjustmentPicker.value as? String, "Light")
        try app.performAccessibilityAudit(for: .hitRegion)
        app.selectRuler("Warmth", in: "Color")
        XCTAssertEqual(app.adjustmentPicker.value as? String, "Color")
        XCTAssertFalse(exposure.exists, "The panel shows one ruler at a time")
    }

    @MainActor
    func testSamplesEditCompareAndSave() throws {
        let empty = try XCUIApplication.launchEmptyLibrary()
        keepScreenshot(empty, named: "1 Empty library")
        empty.terminate()
        let app = try launchSampleLibrary()

        let firstPhoto = app.photos.firstMatch
        XCTAssertTrue(firstPhoto.waitForExistence(timeout: 5))
        sleep(2)
        keepScreenshot(app, named: "2 Library with samples")

        app.buttons["Select"].tap()
        firstPhoto.tap()
        XCTAssertTrue(app.navigationBars["1 Selected"].waitForExistence(timeout: 2))
        XCTAssertTrue(firstPhoto.isSelected)
        keepScreenshot(app, named: "2b Selecting")
        let photos = app.photos
        photos.element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["2 Selected"].waitForExistence(timeout: 2))
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Delete 2 Photos"].waitForExistence(timeout: 2))
        keepScreenshot(app, named: "2c Confirm selection deletion")
        XCTAssertTrue(app.staticTexts["Delete 2 photos?"].exists, "The title resolves its localized inflection")
        app.otherElements["dismiss popup"].tap()
        XCTAssertTrue(app.navigationBars["2 Selected"].waitForExistence(timeout: 2))
        XCTAssertEqual(photos.count, 3, "Cancel keeps all photos and the selection")
        app.buttons["Delete"].tap()
        app.buttons["Delete 2 Photos"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1 photo"].waitForExistence(timeout: 5))
        XCTAssertEqual(photos.count, 1, "Confirm removes exactly the selected photos")
        app.openFirstPhoto()

        let exposure = app.showAdjustments()
        sleep(2)
        keepScreenshot(app, named: "3 Editor")

        let reset = app.buttons["Reset Edits"]
        XCTAssertFalse(reset.isEnabled, "Nothing to reset before the first edit")
        exposure.scrub(bySteps: 12)
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertFalse(reset.isEnabled)
        exposure.dragAcrossRuler()
        XCTAssertFalse(reset.isEnabled, "A drag across the scale must not adjust exposure")
        exposure.scrub(bySteps: 12)
        XCTAssertTrue(reset.isEnabled)
        exposure.doubleTapRuler()
        XCTAssertFalse(reset.isEnabled, "A double tap on the scale returns it to neutral")
        exposure.scrub(bySteps: 12)
        let editedExposure = exposure.value as? String
        app.buttons["Hide Adjustments"].tap()
        XCTAssertFalse(exposure.isHittable)
        app.buttons["Adjust"].tap()
        XCTAssertEqual(exposure.value as? String, editedExposure, "Hiding controls preserves the edit")
        let warmth = app.selectRuler("Warmth", in: "Color")
        warmth.scrub(bySteps: 12)
        let editedWarmth = warmth.value as? String
        sleep(2)
        keepScreenshot(app, named: "4 Edited")

        app.buttons["Compare"].tap()
        XCTAssertTrue(app.staticTexts["Original"].waitForExistence(timeout: 2))
        sleep(2)
        keepScreenshot(app, named: "5 Original")
        app.buttons["Compare"].tap()
        XCTAssertFalse(app.staticTexts["Original"].exists)

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertTrue(warmth.exists, "The panel keeps its ruler when the layout changes")
        XCTAssertEqual(warmth.value as? String, editedWarmth, "The selected adjustment retains its value")
        keepScreenshot(app, named: "6 Landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)

        app.buttons["Save to Photos"].tap()
        app.allowPhotoLibraryAdds()
        XCTAssertTrue(app.alerts["Saved to Photos"].waitForExistence(timeout: 20))
        keepScreenshot(app, named: "7 Saved")
        app.alerts["Saved to Photos"].buttons["OK"].tap()

        deleteCurrentPhoto(app)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts["No Photos"].waitForExistence(timeout: 5), "Deleting the remaining photo returns to the empty library"
        )
    }

    @MainActor
    private func launchSampleLibrary() throws -> XCUIApplication { try XCUIApplication.launchSampleLibrary() }

    @MainActor
    private func removeSamples(_ app: XCUIApplication) { app.removeSamples() }

    @MainActor
    private func deleteCurrentPhoto(_ app: XCUIApplication) {
        app.buttons["More"].tap()
        app.buttons["Delete"].tap()
        app.buttons["Delete Photo"].tap()
    }
}

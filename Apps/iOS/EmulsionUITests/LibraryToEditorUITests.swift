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
        let fit = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "100%"), object: photo)
        XCTAssertEqual(XCTWaiter.wait(for: [fit], timeout: 3), .completed)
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

        let viewport = app.scrollViews.firstMatch.frame
        let screen = app.frame
        let topLeft = app.coordinate(withNormalizedOffset: .zero)
        let firstY = first.frame.minY
        let bottom = topLeft.withOffset(CGVector(dx: first.frame.midX - screen.minX, dy: viewport.maxY - screen.minY - 44))
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .default, thenHoldForDuration: 1)
        XCTAssertLessThan(first.frame.minY, firstY, "Dragging to the edge follows the selection into later rows")
        app.buttons["Done"].tap()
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

    @MainActor
    func testEmptyLibraryContrast() throws {
        let app = try XCUIApplication.launchEmptyLibrary()
        try app.audit(.contrast)
    }

    @MainActor
    func testEmptyLibraryTextScalingAndLabels() throws {
        let app = try XCUIApplication.launchEmptyLibrary()
        try app.performAccessibilityAudit(for: [.textClipped, .dynamicType, .sufficientElementDescription, .trait, .hitRegion])
        app.swipeUp()
        app.swipeUp()
        keepScreenshot(app, named: "Empty library accessibility")
        try app.performAccessibilityAudit(for: [.textClipped, .dynamicType, .sufficientElementDescription, .trait])
    }

    @MainActor
    func testLibraryEditorLooksLabelsTraitsAndHitRegions() throws {
        let app = try launchSampleLibrary()
        defer { removeSamples(app) }
        let photo = app.photos.firstMatch
        keepScreenshot(app, named: "Library accessibility")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        photo.tap()
        app.buttons["Adjust"].tap()
        let ruler = app.otherElements[AccessibilityID.adjustmentRuler]
        XCTAssertTrue(ruler.waitForExistence(timeout: 5))
        XCTAssertEqual(ruler.label, "Exposure")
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
        let photo = app.photos.firstMatch
        photo.tap()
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
        app.photos.firstMatch.tap()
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
        let photo = app.photos.firstMatch
        photo.tap()
        app.buttons["Adjust"].tap()
        XCTAssertTrue(app.otherElements[AccessibilityID.adjustmentRuler].waitForExistence(timeout: 5))
        let group = app.descendants(matching: .any).matching(identifier: "Adjustment group").firstMatch
        XCTAssertEqual(group.value as? String, "Light")
        try app.performAccessibilityAudit(for: .hitRegion)
        group.tap()
        app.buttons["Color"].tap()
        XCTAssertEqual(group.value as? String, "Color")
        XCTAssertEqual(app.otherElements[AccessibilityID.adjustmentRuler].label, "Warmth")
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
        firstPhoto.tap()

        app.buttons["Adjust"].tap()
        let exposure = app.otherElements[AccessibilityID.adjustmentRuler]
        XCTAssertTrue(exposure.waitForExistence(timeout: 5))
        sleep(2)
        keepScreenshot(app, named: "3 Editor")

        let reset = app.buttons["Reset Edits"]
        XCTAssertFalse(reset.isEnabled, "Nothing to reset before the first edit")
        dragRuler(exposure)
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertFalse(reset.isEnabled)
        let scrollStart = exposure.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let scrollEnd = exposure.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.95))
        scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd)
        XCTAssertFalse(reset.isEnabled, "A mostly vertical scroll must not adjust exposure")
        dragRuler(exposure)
        XCTAssertTrue(reset.isEnabled)
        exposure.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).doubleTap()
        XCTAssertFalse(reset.isEnabled, "A double tap on the scale returns it to neutral")
        dragRuler(exposure)
        let editedExposure = exposure.value as? String
        app.buttons["Hide Adjustments"].tap()
        XCTAssertFalse(exposure.isHittable)
        app.buttons["Adjust"].tap()
        XCTAssertEqual(exposure.value as? String, editedExposure, "Hiding controls preserves the edit")
        app.buttons["Adjustment group"].tap()
        app.buttons["Color"].tap()
        let warmth = app.otherElements[AccessibilityID.adjustmentRuler]
        XCTAssertEqual(warmth.label, "Warmth")
        dragRuler(warmth)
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
        XCTAssertEqual(warmth.label, "Warmth", "The panel keeps its group when the layout changes")
        XCTAssertEqual(warmth.value as? String, editedWarmth, "The selected adjustment retains its value")
        keepScreenshot(app, named: "6 Landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)

        allowPhotoLibraryAdds()
        app.buttons["Save to Photos"].tap()
        // Lets the interruption monitor answer the permission alert.
        app.tap()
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
    private func dragRuler(_ ruler: XCUIElement) {
        let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7))
        let end = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    private func deleteCurrentPhoto(_ app: XCUIApplication) {
        app.buttons["More"].tap()
        app.buttons["Delete"].tap()
        app.buttons["Delete Photo"].tap()
    }

    @MainActor
    private func allowPhotoLibraryAdds() {
        addUIInterruptionMonitor(withDescription: "Photo library permission") { alert in
            // XCTest calls interruption handlers on the main thread.
            MainActor.assumeIsolated {
                for label in ["Allow Full Access", "Allow", "OK"] where alert.buttons[label].exists {
                    alert.buttons[label].firstMatch.tap()
                    return true
                }
                return false
            }
        }
    }
}

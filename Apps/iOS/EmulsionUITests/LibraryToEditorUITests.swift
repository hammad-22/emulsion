import XCTest

final class LibraryToEditorUITests: XCTestCase {
    @MainActor
    func testEmptyLibraryContrast() throws {
        let app = try XCUIApplication.launchEmptyLibrary()
        // The sample prints fade in as they render; the audit reads pixels.
        sleep(3)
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
        let app = XCUIApplication.launchLibrary()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))

        let samples = app.buttons["Try Sample Photos"]
        guard samples.waitForExistence(timeout: 2) else { throw XCTSkip("Needs an empty library; uninstall the app first.") }
        keepScreenshot(app, named: "1 Empty library")
        samples.tap()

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
        XCTAssertTrue(samples.waitForExistence(timeout: 5), "Deleting the remaining photo returns to the empty library")
    }

    @MainActor
    func testLooksContrastAndTextClipping() throws {
        try auditLooksReadability()
    }

    @MainActor
    func testLooksContrastAndTextClippingAtLargestTextSize() throws {
        try auditLooksReadability(XCUIApplication.Presentation.largestText)
    }

    @MainActor
    private func auditLooksReadability(_ presentation: [String] = []) throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try XCUIApplication.launchSampleLibrary(presentation)
        defer { removeSamples(app) }
        app.openFirstPhoto()
        app.buttons["Looks"].tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForExistence(timeout: 5))
        let collection = app.collectionViews[AccessibilityID.looksCollection]
        var seen: Set<String> = []
        var measured: Set<String> = []
        var previous: [LooksText] = []
        for page in 0...Self.mostLooksPages {
            if page > 0 { scrollPartway(collection) }
            let texts = try looksTexts(in: collection)
            if page > 0, texts == previous { break }
            keepScreenshot(app, named: page == 0 ? "Looks initial readability" : "Looks text layout \(page)")
            let readable = readableArea(of: collection, in: app)
            measured.formUnion(try measureContrast(of: texts, in: collection, readable: readable))
            try auditReadable(app, for: .contrast, readable: readable, texts: texts)
            seen.formUnion(texts.map(\.label))
            previous = texts
            // The clipping audit scrolls the list itself, which would repeat or skip steps mid-way.
            if page == 0 { try auditReadable(app, for: .textClipped, readable: readable, texts: texts) }
        }
        try auditReadable(
            app, for: .textClipped, readable: readableArea(of: collection, in: app), texts: looksTexts(in: collection))
        XCTAssertEqual(measured, seen, "Every Looks text is measured where it can be read")
    }

    // Enough steps to reach the end of the bundled looks at the largest text size on the smallest screen.
    private static let mostLooksPages = 40
    // WCAG 2.2 success criterion 1.4.6 (AAA): look names, descriptions and headings use the primary
    // color and must keep at least 7:1. The system's secondary color measures 4.72:1 here.
    private static let enhancedTextContrast = 7.0
    // WCAG 2.2 success criterion 1.4.3 (AA), for the section footer, which keeps the system footer style.
    private static let minimumTextContrast = 4.5

    /// Scrolls about a third of the list's height without a fling, so no text passes the readable area between audits.
    @MainActor
    private func scrollPartway(_ collection: XCUIElement) {
        let start = collection.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        let end = collection.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    private struct LooksText: Equatable {
        let label: String
        let frame: CGRect
        let isFooter: Bool
    }

    @MainActor
    private func looksTexts(in collection: XCUIElement) throws -> [LooksText] {
        var texts: [LooksText] = []
        func visit(_ element: any XCUIElementSnapshot) {
            if element.elementType == .staticText, !element.label.isEmpty {
                let isFooter = element.identifier == AccessibilityID.looksFooter
                texts.append(LooksText(label: element.label, frame: element.frame, isFooter: isFooter))
            }
            element.children.forEach(visit)
        }
        visit(try collection.snapshot())
        return texts
    }

    /// The part of the list where text is meant to be read: below a horizontal toolbar, above the screen's edge.
    @MainActor
    private func readableArea(of collection: XCUIElement, in app: XCUIApplication) -> CGRect {
        let list = collection.frame.intersection(app.windows.firstMatch.frame)
        let bar = app.navigationBars["Looks"].frame
        // A horizontal toolbar covers the top of the list; on a folded iPhone Duo it stands beside the list.
        let top = bar.width > bar.height ? max(list.minY, bar.maxY) : list.minY
        return CGRect(x: list.minX, y: top, width: list.width, height: list.maxY - top)
    }

    /// Measures every text at least half inside the readable area and returns the labels measured.
    @MainActor
    private func measureContrast(
        of texts: [LooksText], in collection: XCUIElement, readable: CGRect
    ) throws -> Set<String> {
        // The list's own screenshot is upright in every posture; a whole-screen one is turned on an unfolded iPhone Duo.
        let screenshot = collection.screenshot()
        let origin = collection.frame.origin
        var measured: Set<String> = []
        for text in texts {
            let visible = text.frame.intersection(readable)
            guard visible.height >= text.frame.height / 2 else { continue }
            let region = visible.offsetBy(dx: -origin.x, dy: -origin.y)
            let contrast = try XCTUnwrap(screenshot.textContrast(in: region), "No pixels for \(text.label)")
            let required = text.isFooter ? Self.minimumTextContrast : Self.enhancedTextContrast
            XCTAssertGreaterThanOrEqual(contrast, required, "\(text.label) measures \(contrast):1")
            print("Measured contrast \(contrast):1 (needs \(required):1) for \"\(text.label)\"")
            measured.insert(text.label)
        }
        return measured
    }

    /// Runs a system audit that counts a finding only for an element wholly in the readable area.
    ///
    /// The contrast and text-clipping audits fail text that has scrolled under the sheet's toolbar or
    /// past the bottom of the screen, where it isn't meant to be read (MOV-136: the remnant under the
    /// hard scroll edge measures 1.08:1, the same text below the toolbar 13.94:1). Every finding left
    /// out is printed.
    @MainActor
    private func auditReadable(
        _ app: XCUIApplication, for types: XCUIAccessibilityAuditType, readable: CGRect, texts: [LooksText]
    ) throws {
        try app.performAccessibilityAudit(for: types) { issue in
            let ignored: Bool
            let subject: String
            if let element = issue.element {
                let frame = element.frame
                ignored = !readable.contains(frame)
                subject = "\"\(element.label)\" at \(frame)"
            } else {
                // A finding without an element can't be placed; it is the hidden text only while some text is hidden.
                let hidden = texts.filter { !readable.contains($0.frame) }
                ignored = !hidden.isEmpty
                subject = "no element; not fully readable: \(hidden.map(\.label))"
            }
            if ignored {
                print("Ignored \(issue.compactDescription) outside the readable area \(readable): \(subject)")
            }
            return ignored
        }
    }

    @MainActor
    func testLooksSaveApplyAndDelete() throws {
        try saveApplyAndDeleteLook()
    }

    @MainActor
    func testLooksSaveApplyAndDeleteAtLargestTextSize() throws {
        try saveApplyAndDeleteLook(XCUIApplication.Presentation.largestText)
    }

    @MainActor
    private func saveApplyAndDeleteLook(_ presentation: [String] = []) throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try XCUIApplication.launchSampleLibrary(presentation)
        defer { removeSamples(app) }
        app.openFirstPhoto()
        app.buttons["Looks"].tap()
        let warm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Warm Light'")).firstMatch
        XCTAssertTrue(warm.waitForExistence(timeout: 5))
        let collection = app.collectionViews[AccessibilityID.looksCollection]
        let warmTitle = app.staticTexts["Warm Light"]
        for _ in 0..<5 where warmTitle.exists && !collection.frame.contains(warmTitle.frame) { collection.swipeUp() }
        XCTAssertTrue(warmTitle.isHittable)
        warmTitle.tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForNonExistence(timeout: 5))
        app.buttons["Looks"].tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForExistence(timeout: 5))
        XCTAssertTrue(warm.waitForExistence(timeout: 5))
        XCTAssertTrue(warm.isSelected)
        app.buttons["Save Look"].tap()
        let save = app.alerts["Save Look"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.textFields.firstMatch.tap()
        save.textFields.firstMatch.typeText("Readability Test")
        save.buttons["Save"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Readability Test'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(saved.isHittable, "Saving scrolls to the new look")
        keepScreenshot(app, named: "Saved look")
        app.staticTexts["Readability Test"].tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForNonExistence(timeout: 5))
        app.buttons["Looks"].tap()
        for _ in 0..<5 where !saved.isHittable { app.collectionViews[AccessibilityID.looksCollection].swipeUp() }
        XCTAssertTrue(saved.isSelected)
        app.buttons["Options for Readability Test"].tap()
        XCTAssertTrue(app.buttons["Share Look"].waitForExistence(timeout: 5))
        app.buttons["Delete Look"].tap()
        app.buttons["Delete Look"].tap()
        XCTAssertFalse(saved.exists)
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

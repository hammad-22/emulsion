import XCTest

/// The Looks sheet: readable text at every scroll position, and saving, applying and deleting a look.
final class LooksUITests: XCTestCase {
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
        defer { app.removeSamples() }
        app.openFirstPhoto()
        app.buttons["Looks"].tap()
        XCTAssertTrue(app.navigationBars["Looks"].waitForExistence(timeout: 5))
        let collection = app.collectionViews[AccessibilityID.looksCollection]
        var seen: Set<String> = []
        var measured: Set<String> = []
        var previous = LooksList()
        for page in 0...Self.mostLooksPages {
            if page > 0 { scrollPartway(collection) }
            let list = try looksList(in: collection)
            if page > 0, list == previous { break }
            keepScreenshot(app, named: page == 0 ? "Looks initial readability" : "Looks text layout \(page)")
            let readable = readableArea(of: collection, in: app)
            measured.formUnion(try measureContrast(of: list.texts, in: collection, readable: readable))
            try auditReadable(app, for: .contrast, readable: readable, list: list)
            seen.formUnion(list.texts.map(\.label))
            previous = list
            // The clipping audit scrolls the list itself, which would repeat or skip steps mid-way.
            if page == 0 { try auditReadable(app, for: .textClipped, readable: readable, list: list) }
        }
        try auditReadable(
            app, for: .textClipped, readable: readableArea(of: collection, in: app), list: looksList(in: collection))
        XCTAssertEqual(measured, seen, "Every Looks text is measured where it can be read")
        XCTAssertTrue(measured.contains(Self.lastHeading), "The audit reaches the end of the list")
    }

    // Enough steps to reach the end of the bundled looks at the largest text size on the smallest screen.
    private static let mostLooksPages = 40
    // WCAG 2.2 success criterion 1.4.6 (AAA): look names, descriptions and headings use the primary
    // color and must keep at least 7:1. The system's secondary color measures 4.72:1 here.
    private static let enhancedTextContrast = 7.0
    // WCAG 2.2 success criterion 1.4.3 (AA), for the section footer, which keeps the system footer style.
    private static let minimumTextContrast = 4.5
    private static let lastHeading = "Your Looks"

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

    /// The list as it stands: its texts, and the label of every element in it.
    private struct LooksList: Equatable {
        var texts: [LooksText] = []
        var labels: Set<String> = []
    }

    @MainActor
    private func looksList(in collection: XCUIElement) throws -> LooksList {
        var list = LooksList()
        func visit(_ element: any XCUIElementSnapshot) {
            if !element.label.isEmpty { list.labels.insert(element.label) }
            if element.elementType == .staticText, !element.label.isEmpty {
                let isFooter = element.identifier == AccessibilityID.looksFooter
                list.texts.append(LooksText(label: element.label, frame: element.frame, isFooter: isFooter))
            }
            element.children.forEach(visit)
        }
        visit(try collection.snapshot())
        return list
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

    /// Measures every text at least half inside the readable area, or filling it, and returns the labels measured.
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
            guard visible.height >= min(text.frame.height / 2, readable.height) else { continue }
            let region = visible.offsetBy(dx: -origin.x, dy: -origin.y)
            let contrast = try XCTUnwrap(screenshot.textContrast(in: region), "No pixels for \(text.label)")
            let required = text.isFooter ? Self.minimumTextContrast : Self.enhancedTextContrast
            XCTAssertGreaterThanOrEqual(contrast, required, "\(text.label) measures \(contrast):1")
            print("Measured contrast \(contrast):1 (needs \(required):1) for \"\(text.label)\"")
            measured.insert(text.label)
        }
        return measured
    }

    /// Runs a system audit that leaves out findings for list elements not wholly in the readable area.
    ///
    /// The contrast and text-clipping audits fail text that has scrolled under the sheet's toolbar or
    /// past the bottom of the screen, where it isn't meant to be read (MOV-136: the remnant under the
    /// hard scroll edge measures 1.08:1, the same text below the toolbar 13.94:1). Every finding left
    /// out is printed. Findings for anything outside the list, such as the toolbar, always count.
    /// Known limit: a finding without an element is left out while any list text is partly hidden.
    @MainActor
    private func auditReadable(
        _ app: XCUIApplication, for types: XCUIAccessibilityAuditType, readable: CGRect, list: LooksList
    ) throws {
        try app.performAccessibilityAudit(for: types) { issue in
            let ignored: Bool
            let subject: String
            if let element = issue.element {
                let frame = element.frame
                ignored = list.labels.contains(element.label) && !readable.contains(frame)
                subject = "\"\(element.label)\" at \(frame)"
            } else {
                // A finding without an element can't be placed; it is the hidden text only while some text is hidden.
                let hidden = list.texts.filter { !readable.contains($0.frame) }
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
        defer { app.removeSamples() }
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
}

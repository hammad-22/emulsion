import XCTest

/// Needs an iPhone Duo set partly open before the run, in either orientation; skipped in any other pose.
final class CameraFoldUITests: XCTestCase {
    @MainActor
    func testNoControlSitsUnderTheFoldOrTheCameraCutout() throws {
        continueAfterFailure = true
        let presentations = [
            ("", []), (" xxxLarge text", Self.xxxLargeText),
            (" largest text", XCUIApplication.Presentation.largestText),
            (" right to left", XCUIApplication.Presentation.rightToLeft),
        ]
        for (name, presentation) in presentations {
            let (app, fold) = try launchPartlyOpen(presentation)
            let cutout = app.descendants(matching: .any)[AccessibilityID.cutoutRegion].firstMatch
            XCTAssertTrue(cutout.exists)
            XCTAssertTrue(app.buttons["Warm Light"].waitForExistence(timeout: 5))

            sleep(1)
            keepScreenshot(app, named: "Fold 1 Camera\(name)")
            try expectControls(of: app, clearOf: [fold.frame, cutout.frame])

            app.buttons["ISO"].tap()
            XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.exposureScale].waitForExistence(timeout: 5))
            sleep(1)
            keepScreenshot(app, named: "Fold 2 Exposure scale\(name)")
            try expectControls(of: app, clearOf: [fold.frame, cutout.frame])
        }
    }

    @MainActor
    func testExposureRulerWorksBesideTheFold() throws {
        let (app, _) = try launchPartlyOpen()
        let shutter = app.buttons["Shutter Speed"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        drag(shutter, stops: 2)
        expect(shutter, toHaveValue: "1/125")

        let auto = app.buttons["Auto Exposure"]
        XCTAssertTrue(auto.isHittable, "The whole ruler is on screen")
        auto.tap()
        expect(shutter, toHaveValue: "Auto")

        // One lens leaves out the zoom column, so the ruler changes the height of the controls the most.
        app.buttons["Switch Camera"].tap()
        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 5))
        sleep(1)
        drag(shutter, stops: 2)
        expect(shutter, toHaveValue: "1/125")
    }

    @MainActor
    func testReadoutDragWorksAtLargestText() throws {
        let (app, _) = try launchPartlyOpen(XCUIApplication.Presentation.largestText)
        let shutter = app.buttons["Shutter Speed"]
        for camera in ["back", "front"] {
            if camera == "front" {
                app.buttons["Switch Camera"].tap()
                XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 5))
            }
            sleep(1)
            expect(shutter, toHaveValue: "Auto")
            drag(shutter, stops: 2)
            expect(shutter, toHaveValue: "1/125")
        }
    }

    @MainActor
    func testRecipesStayStillWhenTheShutterValueGetsLonger() throws {
        let (app, _) = try launchPartlyOpen(Self.xxxLargeText)
        let recipe = app.buttons["Warm Light"]
        XCTAssertTrue(recipe.waitForExistence(timeout: 5))
        sleep(1)
        let frame = recipe.frame
        let shutter = app.buttons["Shutter Speed"]
        // Two drags, so neither leaves the top of the screen.
        for _ in 0..<2 {
            drag(shutter, stops: 5)
            sleep(1)
        }
        let isLong = NSPredicate { value, _ in ((value as? XCUIElement)?.value as? String ?? "").count >= 6 }
        expectation(for: isLong, evaluatedWith: shutter)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(recipe.frame, frame)
    }

    private static let xxxLargeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]

    @MainActor
    private func drag(_ readout: XCUIElement, stops: Int) {
        let center = readout.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let distance = CGFloat(stops) * 28
        center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 0, dy: -distance)))
    }

    @MainActor
    private func launchPartlyOpen(_ presentation: [String] = []) throws -> (app: XCUIApplication, fold: XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = [LaunchArgument.reservedRegions] + presentation
        app.launch()
        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 10))
        let fold = app.descendants(matching: .any)[AccessibilityID.foldRegion].firstMatch
        guard fold.waitForExistence(timeout: 1) else { throw XCTSkip("Set an iPhone Duo partly open before the run.") }
        return (app, fold)
    }

    @MainActor
    private func expectControls(of app: XCUIApplication, clearOf regions: [CGRect]) throws {
        // A control may share an edge with a region; frames round to a fraction of a point.
        let regions = regions.map { $0.insetBy(dx: 0.5, dy: 0.5) }
        var checked = 0
        // Frames are whole even where a scroll view cuts the element off.
        func visit(_ element: any XCUIElementSnapshot, visible: CGRect) {
            let frame = element.frame.intersection(visible)
            let isControl = element.elementType == .button || element.elementType == .staticText
            if isControl || element.identifier == AccessibilityID.exposureScale {
                checked += 1
                for region in regions {
                    XCTAssertTrue(frame.intersection(region).isEmpty, "\(element.label) \(frame) is under \(region)")
                }
            }
            for child in element.children { visit(child, visible: element.elementType == .scrollView ? frame : visible) }
        }
        visit(try app.snapshot(), visible: .infinite)
        XCTAssertGreaterThan(checked, 10, "The camera's controls were found")
    }
}

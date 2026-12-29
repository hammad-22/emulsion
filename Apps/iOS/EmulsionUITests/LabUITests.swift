#if LAB
    import XCTest

    final class LabUITests: XCTestCase {
        @MainActor
        func testDeletedProvisionalLookStaysDeletedAfterRelaunch() throws {
            let app = try XCUIApplication.launchSampleLibrary()
            defer { app.removeSamples() }
            let options = app.buttons["Options for Warm Portrait · provisional"]
            func openSavedLooks() {
                _ = openEditor(app)
                let looks = app.buttons["Looks"]
                // On the folded Duo the Lab button pushes Looks into the system overflow.
                if !looks.exists { app.buttons["BottomOverflowBarButtonItem"].tap() }
                XCTAssertTrue(looks.waitForExistence(timeout: 5))
                looks.tap()
                let list = app.collectionViews[AccessibilityID.looksCollection]
                XCTAssertTrue(list.waitForExistence(timeout: 5))
                reveal(app.staticTexts["Your Looks"], in: app)
                list.swipeUp()
            }
            openSavedLooks()
            XCTAssertTrue(options.waitForExistence(timeout: 5))
            options.tap()
            app.buttons["Delete Look"].tap()
            app.buttons["Delete Look"].tap()
            XCTAssertTrue(options.waitForNonExistence(timeout: 5))
            keepScreenshot(app, named: "Deleted provisional look")

            app.terminate()
            app.launch()
            openSavedLooks()
            keepScreenshot(app, named: "Saved looks after relaunch")
            XCTAssertFalse(options.exists)
            XCTAssertTrue(app.staticTexts["Save your current edit as a look, or import one to make it yours."].exists)
            app.buttons["Done"].firstMatch.tap()
        }

        /// Swipes to reach any row of the panel's longest tab.
        private static let maxScrolls = 8

        @MainActor
        func testCameraShowsLabBadge() {
            let app = XCUIApplication()
            app.launch()

            XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.viewfinder].waitForExistence(timeout: 10))
            let badge = app.descendants(matching: .any)[AccessibilityID.labBadge]
            XCTAssertTrue(badge.waitForExistence(timeout: 5))
            XCTAssertEqual(badge.label, "Lab build")
            sleep(1)  // Lets the viewfinder's first frames land before the screenshot.
            keepScreenshot(app, named: "Lab 1 Camera badge")
        }

        /// The format menu lists every choice, and picking one changes what the shutter captures.
        @MainActor
        func testCaptureFormatMenuChoosesRAWThenBoth() {
            let app = XCUIApplication()
            app.launch()

            let menu = app.descendants(matching: .any)[AccessibilityID.labCaptureFormat]
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            choose("RAW", in: menu, app: app)
            XCTAssertEqual(menu.value as? String, "RAW")
            menu.tap()
            for title in ["Auto", "ProRAW", "Both"] {
                XCTAssertTrue(menuItem(title, in: app).waitForExistence(timeout: 5), "\(title) is listed")
            }
            keepScreenshot(app, named: "Lab 2 Capture format menu")
            menuItem("Both", in: app).tap()
            XCTAssertEqual(menu.value as? String, "Both, captures RAW + ProRAW")
            XCTAssertEqual(menu.label, "Capture format")
            keepScreenshot(app, named: "Lab 3 Both formats")
            choose("Auto", in: menu, app: app)
        }

        /// A "Both" press from the camera stores a pair, notes its gap, and the Lab panel shows how the photo was
        /// captured; the library opened from the camera carries the lab's data.
        @MainActor
        func testBothCaptureShowsPairInLibraryAndPanel() throws {
            let app = XCUIApplication()
            app.launch()
            let menu = app.descendants(matching: .any)[AccessibilityID.labCaptureFormat]
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            choose("Both", in: menu, app: app)
            defer {
                choose("Auto", in: menu, app: app)
            }
            app.buttons["Take Photo"].tap()
            let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '2 photos · gap'")).firstMatch
            XCTAssertTrue(note.waitForExistence(timeout: 10), "the pair note shows")
            keepScreenshot(app, named: "Lab 9 Pair note")

            app.buttons["Library"].tap()
            XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.photos.count, 2, "both frames are stored")
            keepScreenshot(app, named: "Lab 10 Library tags")
            _ = openEditor(app)
            openLabPanel(app)
            let frame = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Frame ' AND label CONTAINS ' of 2'"))
                .firstMatch
            reveal(frame, in: app)
            keepScreenshot(app, named: "Lab 11 Capture row")
            closeLabPanel(app)
            app.removeSamples()
            app.buttons["Camera"].tap()
            XCTAssertTrue(menu.waitForExistence(timeout: 5))
        }

        /// Opening the Lab panel and looking through its effect tabs, touching nothing, leaves the photo exactly as it
        /// was (MOV-189): at approved values the lab renders as the main app.
        @MainActor
        func testLabPanelOpensAndClosingItChangesNothing() throws {
            let app = try XCUIApplication.launchSampleLibrary()
            defer { app.removeSamples() }
            let photo = openEditor(app)
            let before = settledScreenshot(of: photo)

            openLabPanel(app)
            keepScreenshot(app, named: "Lab 4 Editor panel")
            for tab in ["Grain", "Leak"] { showTab(tab, in: app) }
            reveal(app.buttons[AccessibilityID.labShuffle], in: app)
            keepScreenshot(app, named: "Lab 5 Leak tab")
            closeLabPanel(app)
            XCTAssertEqual(settledScreenshot(of: photo), before, "The photo is unchanged after the Lab panel closes")
        }

        /// Dragging a halation and a grain ruler changes the photo; A/B, Copy and the numbers overlay respond.
        @MainActor
        func testLabRulersABAndNumbers() throws {
            let app = try XCUIApplication.launchSampleLibrary()
            defer { app.removeSamples() }
            let photo = openEditor(app)
            let approved = settledScreenshot(of: photo)
            openLabPanel(app)

            let halation = ruler(titled: "Halation", in: app)
            let halationBefore = halation.value as? String
            drag(halation)
            XCTAssertNotEqual(halation.value as? String, halationBefore, "The halation ruler moved")
            showTab("Grain", in: app)
            let grain = ruler(titled: "Grain", in: app)
            let grainBefore = grain.value as? String
            drag(grain)
            XCTAssertNotEqual(grain.value as? String, grainBefore, "The grain ruler moved")
            keepScreenshot(app, named: "Lab 6 Rulers dragged")

            showTab("Compare", in: app)
            reveal(app.buttons["Save A"], in: app).tap()
            XCTAssertEqual(shownSlot(in: app), "A")
            showTab("Grain", in: app)
            drag(ruler(titled: "Grain", in: app))
            showTab("Compare", in: app)
            XCTAssertEqual(shownSlot(in: app), "Current edit", "An edit after Save A no longer shows A")
            reveal(app.buttons["Save B"], in: app).tap()
            XCTAssertEqual(shownSlot(in: app), "B")
            reveal(app.buttons[AccessibilityID.labSwitchSlot], in: app).tap()
            XCTAssertEqual(shownSlot(in: app), "A", "Switch shows the other slot")
            reveal(app.buttons[AccessibilityID.labCopy], in: app).tap()
            keepScreenshot(app, named: "Lab 7 Compare")

            showTab("Numbers", in: app)
            // A Form row's switch toggles from its knob, at the trailing edge.
            reveal(app.switches[AccessibilityID.labNumbersToggle], in: app)
                .coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            XCTAssertEqual(app.switches[AccessibilityID.labNumbersToggle].value as? String, "1")
            closeLabPanel(app)
            XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.labNumbers].waitForExistence(timeout: 5))
            XCTAssertNotEqual(settledScreenshot(of: photo), approved, "The photo follows the lab rulers")
            keepScreenshot(app, named: "Lab 8 Numbers overlay")
        }

        /// Preview timings are logged only for the edit they measured: a change after Measure Preview turns Add to Log
        /// off until the new edit is measured.
        @MainActor
        func testAddToLogFollowsTheMeasuredEdit() throws {
            let app = try XCUIApplication.launchSampleLibrary()
            defer { app.removeSamples() }
            _ = openEditor(app)
            openLabPanel(app)
            showTab("Numbers", in: app)
            let addToLog = app.buttons["Add to Log"]
            XCTAssertFalse(reveal(addToLog, in: app).isEnabled, "nothing measured yet")
            reveal(app.buttons["Measure Preview"], in: app).tap()
            XCTAssertTrue(addToLog.wait(for: \.isEnabled, toEqual: true, timeout: 30), "the measured edit can be logged")

            showTab("Grain", in: app)
            drag(ruler(titled: "Grain", in: app))
            showTab("Numbers", in: app)
            XCTAssertFalse(reveal(addToLog, in: app).isEnabled, "timings of the earlier edit aren't logged for this one")
            closeLabPanel(app)
        }

        @MainActor
        private func openEditor(_ app: XCUIApplication) -> XCUIElement {
            let cell = app.photos.firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 10))
            cell.tap()
            // Unfolded, a tap previews the photo beside the grid; Edit Photo opens the editor.
            let editPhoto = app.buttons["Edit Photo"]
            if editPhoto.waitForExistence(timeout: 3) { editPhoto.tap() }
            let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Edited photo")).firstMatch
            XCTAssertTrue(photo.waitForExistence(timeout: 10))
            return photo
        }

        @MainActor
        private func openLabPanel(_ app: XCUIApplication) {
            let button = app.buttons[AccessibilityID.labPanelButton]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            button.tap()
            XCTAssertTrue(app.segmentedControls[AccessibilityID.labSections].waitForExistence(timeout: 5))
        }

        /// Scrolls the panel's list until `element` is on screen; each tab's buttons sit below its rulers.
        @MainActor
        @discardableResult
        private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> XCUIElement {
            let list = app.collectionViews.firstMatch
            for _ in 0..<Self.maxScrolls where !(element.exists && element.isHittable) { list.swipeUp(velocity: .slow) }
            XCTAssertTrue(element.isHittable, "\(element) is reachable")
            return element
        }

        @MainActor
        private func showTab(_ title: String, in app: XCUIApplication) {
            let tabs = app.segmentedControls[AccessibilityID.labSections]
            let list = app.collectionViews.firstMatch
            // By frame: a row half scrolled out makes `isHittable` throw rather than return false.
            for _ in 0..<Self.maxScrolls where !(tabs.exists && list.frame.contains(tabs.frame)) { list.swipeDown(velocity: .slow) }
            tabs.buttons[title].tap()
        }

        @MainActor
        private func closeLabPanel(_ app: XCUIApplication) {
            // Folded Duo: the sheet's bar is vertical and isn't a navigation bar to the test.
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.segmentedControls[AccessibilityID.labSections].waitForNonExistence(timeout: 5))
        }

        @MainActor
        private func ruler(titled title: String, in app: XCUIApplication) -> XCUIElement {
            // Within the panel's list: unfolded, the editor's own inspector has rulers of the same titles.
            let ruler = app.collectionViews.firstMatch.otherElements.matching(identifier: AccessibilityID.adjustmentRuler)
                .matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(ruler.waitForExistence(timeout: 5), "\(title) ruler")
            return reveal(ruler, in: app)
        }

        @MainActor
        private func drag(_ ruler: XCUIElement) {
            let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7))
            let end = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
            start.press(forDuration: 0.05, thenDragTo: end)
        }

        /// The element's pixels once two captures a second apart agree, so a render still landing isn't compared.
        @MainActor
        private func settledScreenshot(of element: XCUIElement) -> Data {
            var last = element.screenshot().pngRepresentation
            for _ in 0..<10 {
                sleep(1)
                let next = element.screenshot().pngRepresentation
                if next == last { return next }
                last = next
            }
            return last
        }

        /// What the Compare tab's Showing row says: a slot's title, or "Current edit".
        @MainActor
        private func shownSlot(in app: XCUIApplication) -> String? {
            let row = reveal(app.descendants(matching: .any)[AccessibilityID.labShowingSlot], in: app)
            return row.value as? String
        }

        /// A menu choice by its title; iOS 27 reads a choice with a subtitle as "Title, subtitle".
        @MainActor
        private func menuItem(_ title: String, in app: XCUIApplication) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
        }

        @MainActor
        private func choose(_ title: String, in menu: XCUIElement, app: XCUIApplication) {
            menu.tap()
            let option = menuItem(title, in: app)
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
        }
    }
#endif

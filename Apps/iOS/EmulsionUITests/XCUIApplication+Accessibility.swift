import XCTest

extension XCUIApplication {
    enum Presentation {
        /// AX5, the largest accessibility text size.
        static let largestText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        /// Xcode's right-to-left pseudolanguage: English text laid out right to left.
        static let rightToLeft = ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"]
    }

    /// Whether the window has the room of an unfolded iPhone Duo, read from its shape so that a missing expanded layout
    /// fails instead of passing as a compact one.
    @MainActor
    var expectsExpandedCanvas: Bool { min(frame.width, frame.height) >= 600 }

    var photos: XCUIElementQuery { buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo from'")) }

    @MainActor
    static func launchLibrary(_ presentation: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = LaunchArgument.libraryArguments + presentation
        app.launch()
        return app
    }

    @MainActor
    static func launchEmptyLibrary(_ presentation: [String] = []) throws -> XCUIApplication {
        let app = launchLibrary(presentation)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5), "--library opens the library")
        let importButton = app.buttons["Import"]
        guard importButton.waitForExistence(timeout: 5) && app.staticTexts["No Photos"].exists else {
            // Skip only for a library that already has photos; a missing action is a failure.
            XCTAssertTrue(app.photos.firstMatch.exists, "An empty library offers Import")
            throw XCTSkip("Needs an empty library; uninstall the isolated proof app first.")
        }
        for _ in 0..<3 where !importButton.isHittable { app.windows.firstMatch.swipeUp() }
        return app
    }

    @MainActor
    static func launchSampleLibrary(_ presentation: [String] = []) throws -> XCUIApplication {
        let app = try launchEmptyLibrary(presentation)
        app.terminate()
        app.launchArguments.append(LaunchArgument.sampleLibraryArgument)
        app.launch()
        XCTAssertTrue(app.photos.firstMatch.waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    func openFirstPhoto() { openPhoto(at: 0) }

    @MainActor
    func openPhoto(at index: Int) {
        let photo = photos.element(boundBy: index)
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        let editPhoto = buttons["Edit Photo"]
        if editPhoto.waitForExistence(timeout: 2) { editPhoto.tap() }
        XCTAssertTrue(buttons["Looks"].waitForExistence(timeout: 5))
    }

    /// Answers the Photos permission prompt, which appears once the export has rendered, unless it was answered before.
    @MainActor
    func allowPhotoLibraryAdds() {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"].firstMatch
        let deadline = Date.now.addingTimeInterval(30)
        while Date.now < deadline, !alerts.firstMatch.exists {
            if allow.waitForExistence(timeout: 1) { return allow.tap() }
        }
    }

    @MainActor
    func removeSamples() {
        if navigationBars["Looks"].exists { buttons["Done"].tap() }
        if !navigationBars["Library"].exists { buttons["BackButton"].tap() }
        guard buttons["Select"].waitForExistence(timeout: 5) else { return }
        buttons["Select"].tap()
        let count = photos.count
        for index in 0..<count { photos.element(boundBy: index).tap() }
        buttons["Delete"].tap()
        buttons[count == 1 ? "Delete 1 Photo" : "Delete \(count) Photos"].tap()
        XCTAssertTrue(staticTexts["No Photos"].waitForExistence(timeout: 5))
    }

    /// Skips contrast on a folded iPhone Duo, where that audit is unreliable (MOV-140).
    @MainActor
    func audit(_ types: XCUIAccessibilityAuditType, file: StaticString = #filePath, line: UInt = #line) throws {
        var types = types
        if types.contains(.contrast), Self.isFoldedDuo {
            types.remove(.contrast)
            if types.isEmpty { throw XCTSkip("The contrast audit can't read a folded iPhone Duo.") }
        }
        try performAccessibilityAudit(for: types) { issue in
            let element = issue.element.map { "\($0.elementType.rawValue) \"\($0.label)\" \($0.identifier)" } ?? "no element"
            XCTFail("\(issue.compactDescription): \(element)", file: file, line: line)
            return true
        }
    }

    /// The outer screen comes first; folded, the inner one is off.
    @MainActor
    static var isFoldedDuo: Bool {
        XCUIScreen.screens.dropFirst().contains { $0.screenshot().isBlank }
    }
}

extension XCTestCase {
    /// Even after a failure: later tests skip a library that has photos.
    @MainActor
    func emptyLibraryAfterwards(_ app: XCUIApplication) {
        addTeardownBlock { @MainActor in
            // Relaunching leaves the share sheet or alert, wherever it was.
            app.terminate()
            app.launchArguments = LaunchArgument.libraryArguments
            app.launch()
            app.removeSamples()
        }
    }
}

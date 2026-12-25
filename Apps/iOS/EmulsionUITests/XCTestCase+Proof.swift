import XCTest

extension XCTestCase {
    @MainActor
    func keepScreenshot(_ app: XCUIApplication, named name: String) {
        // On iPhone Duo the app's own screenshot can be the screen that is off.
        let shots = XCUIScreen.screens.count > 1 ? XCUIScreen.screens.map { $0.screenshot() } : [app.screenshot()]
        for shot in shots where !shot.isBlank || shots.count == 1 {
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func expect(_ element: XCUIElement, toHaveValue value: String, timeout: TimeInterval = 5) {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: timeout), .completed, "value is \(value)")
    }

    /// Newest first: deletes the capture a test just took.
    @MainActor
    func deleteNewestPhoto(_ app: XCUIApplication) {
        let remaining = app.photos.count - 1
        app.photos.firstMatch.press(forDuration: 1)
        app.buttons["Delete"].tap()
        app.buttons["Delete 1 Photo"].tap()
        let deleted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", remaining), object: app.photos)
        XCTAssertEqual(XCTWaiter.wait(for: [deleted], timeout: 5), .completed)
    }

    /// Also keeps the accessibility tree in reading order; not a record of VoiceOver use.
    @MainActor
    func keepProof(_ app: XCUIApplication, named name: String) throws {
        keepScreenshot(app, named: name)
        var lines: [String] = []
        func visit(_ element: any XCUIElementSnapshot) {
            if !element.label.isEmpty {
                let value = (element.value as? String).flatMap { $0.isEmpty ? nil : ", value \"\($0)\"" } ?? ""
                let state = (element.isSelected ? ", selected" : "") + (element.isEnabled ? "" : ", dimmed")
                lines.append("\(Self.role(element.elementType)) \"\(element.label)\"\(value)\(state)")
            }
            element.children.forEach(visit)
        }
        visit(try app.snapshot())
        let attachment = XCTAttachment(string: lines.joined(separator: "\n"))
        attachment.name = "\(name) spoken"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func role(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .button: "Button"
        case .staticText: "Text"
        case .image: "Image"
        case .navigationBar: "Navigation bar"
        case .toggle, .switch: "Toggle"
        case .cell: "Cell"
        default: "Element"
        }
    }
}

import XCTest

/// The paper print switch with the Color adjustments (MOV-213): off, on, then off again.
final class PaperPrintUITests: XCTestCase {
    @MainActor
    func testPaperPrintTurnsOnAndOff() throws {
        let app = try XCUIApplication.launchSampleLibrary()
        defer { app.removeSamples() }
        app.openFirstPhoto()
        app.showAdjustments()
        app.selectRuler("Warmth", in: "Color")
        let paper = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paper Print'")).firstMatch
        XCTAssertTrue(paper.waitForExistence(timeout: 5))
        XCTAssertTrue(paper.isHittable)
        expect(paper, toHaveValue: "0")
        sleep(2)
        try keepProof(app, named: "Paper 1 off")

        tapSwitch(paper)
        expect(paper, toHaveValue: "1")
        sleep(2)
        try keepProof(app, named: "Paper 2 on")

        tapSwitch(paper)
        expect(paper, toHaveValue: "0")
        sleep(2)
        try keepProof(app, named: "Paper 3 off again")
    }

    /// The inspector's switch reacts at its trailing end only, the panels' button anywhere.
    @MainActor
    private func tapSwitch(_ element: XCUIElement) {
        let isWide = element.frame.width > 200
        element.coordinate(withNormalizedOffset: CGVector(dx: isWide ? 0.93 : 0.5, dy: 0.5)).tap()
    }
}

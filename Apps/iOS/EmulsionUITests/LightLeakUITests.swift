import XCTest

/// The light leak (MOV-150): Tungsten 800 on a sample photo, the leak set to 60, then shuffled twice.
final class LightLeakUITests: XCTestCase {
    /// Ruler points per hundredth (`AdjustmentRuler.tickSpacing`); dragging left raises the value.
    private static let pointsPerStep = 10.0
    private static let target = 60
    /// Small drags can stop a step short of the target.
    private static let tolerance = 2

    @MainActor
    func testLightLeakAndShuffle() throws {
        let app = try XCUIApplication.launchSampleLibrary()
        defer { app.removeSamples() }
        app.photos.firstMatch.tap()
        app.buttons["Looks"].tap()
        let look = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tungsten 800'")).firstMatch
        XCTAssertTrue(app.navigationBars["Looks"].waitForExistence(timeout: 5))
        for _ in 0..<4 where !look.exists || !look.isHittable { app.swipeUp() }
        look.tap()

        app.buttons["Adjust"].tap()
        let ruler = app.otherElements[AccessibilityID.adjustmentRuler]
        XCTAssertTrue(ruler.waitForExistence(timeout: 5))
        app.buttons["Adjustment group"].tap()
        app.buttons["Texture"].tap()
        app.buttons["Light Leak"].tap()
        XCTAssertEqual(ruler.label, "Light Leak")
        let shuffle = app.buttons["Shuffle Light Leak"]
        XCTAssertTrue(shuffle.exists)
        XCTAssertFalse(shuffle.isEnabled, "Nothing to shuffle without a leak")

        for _ in 0..<6 {
            let value = Int((ruler.value as? String) ?? "") ?? 0
            guard abs(value - Self.target) > Self.tolerance / 2 else { break }
            let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let steps = max(-30, min(30, Self.target - value))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -Double(steps) * Self.pointsPerStep, dy: 0)))
        }
        let amount = try XCTUnwrap(ruler.value as? String)
        XCTAssertLessThanOrEqual(abs((Int(amount) ?? 0) - Self.target), Self.tolerance, amount)
        XCTAssertTrue(shuffle.isEnabled)
        sleep(2)
        try keepProof(app, named: "Light leak 1 at 60")
        shuffle.tap()
        sleep(2)
        try keepProof(app, named: "Light leak 2 shuffled once")
        shuffle.tap()
        sleep(2)
        try keepProof(app, named: "Light leak 3 shuffled twice")
        XCTAssertEqual(ruler.value as? String, amount, "Shuffle keeps the amount")
    }
}

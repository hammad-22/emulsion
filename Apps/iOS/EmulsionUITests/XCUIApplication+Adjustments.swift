import XCTest

/// The editor's adjustments in every layout: the compact panel, Duo's vertical panel (one ruler each) and the inspector.
extension XCUIApplication {
    /// The menu that picks what the panel's one ruler adjusts; the inspector has none.
    var adjustmentPicker: XCUIElement {
        buttons.matching(NSPredicate(format: "label IN {'Adjustment group', 'Choose Adjustment'}")).firstMatch
    }

    func ruler(_ name: String) -> XCUIElement {
        otherElements.matching(identifier: AccessibilityID.adjustmentRuler).matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    /// The expanded canvas shows them without a tap.
    @MainActor
    func showAdjustments() -> XCUIElement {
        if buttons["Adjust"].exists { buttons["Adjust"].tap() }
        let exposure = ruler("Exposure")
        XCTAssertTrue(exposure.waitForExistence(timeout: 5))
        return exposure
    }

    @MainActor
    func selectRuler(_ name: String, in group: String) -> XCUIElement {
        let ruler = ruler(name)
        if ruler.exists { return ruler }
        let picksGroup = adjustmentPicker.label == "Adjustment group"
        adjustmentPicker.tap()
        buttons[picksGroup ? group : name].firstMatch.tap()
        if picksGroup, !ruler.waitForExistence(timeout: 1) { buttons[name].tap() }
        XCTAssertTrue(ruler.waitForExistence(timeout: 5), "\(group) offers \(name)")
        return ruler
    }
}

extension XCUIElement {
    private static let scaleCenter = CGVector(dx: 0.5, dy: 0.7)

    /// Drags a ruler's scale; a positive distance raises the value. Beside the photo on Duo the ruler is vertical and
    /// rises upward, elsewhere it rises leftward.
    @MainActor
    func scrub(by points: CGFloat) {
        let center = coordinate(withNormalizedOffset: Self.scaleCenter)
        center.withOffset(alongRuler(points / 2)).press(forDuration: 0.05, thenDragTo: center.withOffset(alongRuler(-points / 2)))
    }

    /// Drags almost square to a ruler's scale, as a scroll that starts on it does.
    @MainActor
    func dragAcrossRuler() {
        let start = coordinate(withNormalizedOffset: Self.scaleCenter)
        let (across, along) = (30.0, 5.0)
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(isVerticalRuler ? CGVector(dx: across, dy: along) : CGVector(dx: along, dy: across)))
    }

    @MainActor
    func doubleTapRuler() { coordinate(withNormalizedOffset: Self.scaleCenter).doubleTap() }

    @MainActor
    private var isVerticalRuler: Bool { frame.height > frame.width }

    @MainActor
    private func alongRuler(_ points: CGFloat) -> CGVector {
        isVerticalRuler ? CGVector(dx: 0, dy: points) : CGVector(dx: points, dy: 0)
    }
}

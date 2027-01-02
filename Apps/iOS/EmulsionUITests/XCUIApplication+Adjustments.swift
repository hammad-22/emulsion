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
    @discardableResult
    func showAdjustments() -> XCUIElement {
        let toggle = buttons.matching(NSPredicate(format: "label IN {'Adjust', 'Hide Adjustments'}")).firstMatch
        if toggle.waitForExistence(timeout: 5), toggle.label == "Adjust" { toggle.tap() }
        let exposure = ruler("Exposure")
        XCTAssertTrue(exposure.waitForExistence(timeout: 5))
        return exposure
    }

    /// `menuTitle` is the control's title in Duo's menu when it isn't its accessibility label, which menu items ignore;
    /// the first match is chosen.
    @MainActor
    @discardableResult
    func selectRuler(_ name: String, in group: String, menuTitle: String? = nil) -> XCUIElement {
        let ruler = ruler(name)
        if ruler.exists { return ruler }
        let picksGroup = adjustmentPicker.label == "Adjustment group"
        if !picksGroup || !buttons[name].exists {
            adjustmentPicker.tap()
            if picksGroup { buttons[group].firstMatch.tap() }
        }
        buttons[picksGroup ? name : menuTitle ?? name].firstMatch.tap()
        XCTAssertTrue(ruler.waitForExistence(timeout: 5), "\(group) offers \(name)")
        return ruler
    }

    /// Whether the photo has edits to reset.
    @MainActor
    var canResetEdits: Bool {
        withResetEdits { button, isInMenu in
            let isEnabled = button.isEnabled
            if isInMenu {
                coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
                XCTAssertTrue(button.waitForNonExistence(timeout: 5))
            }
            return isEnabled
        }
    }

    @MainActor
    func resetEdits() { withResetEdits { button, _ in button.tap() } }

    /// In the More menu on a folded Duo, whose side bar is full.
    @MainActor
    private func withResetEdits<Result>(_ body: (_ button: XCUIElement, _ isInMenu: Bool) -> Result) -> Result {
        let button = buttons["Reset Edits"]
        let isInMenu = !button.exists
        if isInMenu {
            buttons["More"].tap()
            XCTAssertTrue(button.waitForExistence(timeout: 5))
        }
        return body(button, isInMenu)
    }
}

extension XCUIElement {
    private static let scaleCenter = CGVector(dx: 0.5, dy: 0.7)
    /// Mirrors `AdjustmentRuler.tickSpacing`.
    private static let pointsPerStep: CGFloat = 10

    /// Drags a ruler's scale; positive steps raise the value. Beside the photo on Duo the ruler is vertical and
    /// rises upward, elsewhere it rises leftward.
    @MainActor
    func scrub(bySteps steps: Int) {
        let travel = CGFloat(steps) * Self.pointsPerStep
        // Starts on the scale however short the ruler is; the drag may end past it.
        let reach = max(frame.width, frame.height) / 4
        let start = coordinate(withNormalizedOffset: Self.scaleCenter)
            .withOffset(rulerOffset(along: max(-reach, min(reach, travel / 2))))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(rulerOffset(along: -travel)))
    }

    /// Drags almost square to a ruler's scale, as a scroll that starts on it does.
    @MainActor
    func dragAcrossRuler() {
        let start = coordinate(withNormalizedOffset: Self.scaleCenter)
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(rulerOffset(along: 5, across: 30)))
    }

    @MainActor
    func doubleTapRuler() { coordinate(withNormalizedOffset: Self.scaleCenter).doubleTap() }

    @MainActor
    private func rulerOffset(along: CGFloat, across: CGFloat = 0) -> CGVector {
        let isVertical = frame.height > frame.width
        return isVertical ? CGVector(dx: across, dy: along) : CGVector(dx: along, dy: across)
    }
}

import Testing

@testable import EmulsionKit

struct StraightenControlTests {
    private let control = StraightenControl()

    @Test(arguments: [(0.0, "0.0°"), (-0.04, "0.0°"), (4, "+4.0°"), (-4.25, "-4.3°")])
    func theReadoutShowsTenthsAndASign(degrees: Double, text: String) {
        #expect(control.formatted(degrees).replacing("\u{2212}", with: "-") == text)
    }

    @Test(arguments: [
        (0.0, "Level"), (0.04, "Level"), (3, "3 degrees clockwise"), (-2.5, "2.5 degrees counterclockwise"),
    ])
    func voiceOverHearsWhichWayItTurns(degrees: Double, spoken: String) {
        #expect(control.accessibilityValue(degrees) == spoken)
    }
}

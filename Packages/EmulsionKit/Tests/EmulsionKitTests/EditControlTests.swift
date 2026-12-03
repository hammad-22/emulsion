import EmulsionCore
import Testing

@testable import EmulsionKit

@MainActor struct EditControlTests {
    @Test(arguments: RenderProcess.allCases) func adjustmentControlsConformWithTheirOwnValues(process: RenderProcess) {
        var adjustments = Adjustments.defaults(for: process)
        adjustments.warmth = 0.3
        let asShot = CameraWhiteBalance(temperature: 5200, tint: 8)
        for group in AdjustmentGroup.allCases {
            for control in group.controls(whiteBalanceAsShot: asShot, process: process) {
                func check<Control: EditControl>(_ generic: Control, _ edit: Control.Edit) {
                    #expect(generic.title(in: edit) == control.title(for: process))
                    #expect(generic.accessibilityLabel(in: edit) == control.accessibilityLabel(for: process))
                    #expect(generic.neutral(in: edit) == control.neutral(in: adjustments))
                    #expect(generic.range == control.range && generic.increment == control.increment && generic.id == control.id)
                    #expect(generic.formatted(0.25) == control.formatted(0.25))
                    #expect(generic.accessibilityValue(0.25) == control.accessibilityValue(0.25))
                }
                check(control, adjustments)
            }
        }
    }
}

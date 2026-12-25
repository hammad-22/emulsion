import EmulsionCore
import EmulsionKit
import Testing

struct TestStripTests {
    @Test(arguments: TestStrip.allCases)
    func stripAlwaysIncludesCurrentPrintAndFourDistinctAlternatives(_ strip: TestStrip) {
        for value in [-3.0, -1, -0.9, 0, 0.35, 0.95, 1, 3] {
            var edit = Adjustments()
            edit.exposure = value
            edit.warmth = value
            edit.grain = value
            edit.seed = 897
            edit = edit.clamped()
            let prints = strip.prints(of: edit)
            #expect(prints.contains(edit))
            #expect(Set(prints).count == 5)
            #expect(prints.allSatisfy { $0 == $0.clamped() && $0.seed == edit.seed })
            #expect(prints.map(strip.value) == prints.map(strip.value).sorted())
        }
    }
}

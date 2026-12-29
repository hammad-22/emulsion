import EmulsionCore
import EmulsionKit
import Testing

struct AdjustmentsProcessTests {
    @Test func untouchedTextureTakesTheNewProcessDefaults() {
        let digicam = Adjustments().converted(to: .digicam)
        #expect(digicam == Adjustments.defaults(for: .digicam))
        #expect(digicam.converted(to: .film) == Adjustments())
    }

    @Test func chosenTextureCarriesOver() {
        var edit = Adjustments()
        edit.grain = 0.9
        edit.exposure = 1
        let digicam = edit.converted(to: .digicam)
        #expect(digicam.grain == 0.9)
        #expect(digicam.halation == Adjustments.defaults(for: .digicam).halation)
        #expect(digicam.exposure == 1)
        #expect(edit.converted(to: .film) == edit)
    }
}

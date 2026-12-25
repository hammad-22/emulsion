import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// The editor's backing choice (MOV-143).
struct BackingChoiceTests {
    @Test func theDefaultEditIsBackedWithoutLampEnergy() {
        let edit = Adjustments()
        #expect(edit.hasAntihalationBacking && edit.backing == .remJet && edit.highlightEnergyStops == 0)
    }

    @Test(arguments: FilmStockChoice.allCases)
    func removingAndRestoringTheBackingReturnsTheSameEdit(stock: FilmStockChoice) {
        var edit = Adjustments()
        (edit.stock, edit.halation, edit.exposure, edit.seed) = (stock, 0.8, 1, 42)
        let backed = edit
        edit.hasAntihalationBacking = false
        var expected = backed
        (expected.backing, expected.highlightEnergyStops) = (.unbacked, stock.unbackedLampEnergyStops)
        #expect(edit == expected)
        edit.hasAntihalationBacking = true
        #expect(edit == backed)
    }

    @Test(arguments: [CuratedLooks.nightGlow, CuratedLooks.tungsten800])
    func anUnbackedLookSurvivesTryingABacking(look: Adjustments) {
        var edit = look
        edit.hasAntihalationBacking = true
        #expect(edit.backing == .remJet && edit.highlightEnergyStops == 0)
        edit.hasAntihalationBacking = false
        #expect(edit == look)
    }

    /// 7.8 is Night Glow's before 16 Nov 2026, which saved edits may still have.
    @Test(arguments: [5, 7.8])
    func anEditsOwnLampEnergyGoesWithItsMissingBacking(stops: Double) {
        var edit = Adjustments()
        (edit.backing, edit.highlightEnergyStops) = (.unbacked, stops)
        let own = edit
        edit.hasAntihalationBacking = false
        #expect(edit == own)
        edit.hasAntihalationBacking = true
        #expect(edit == Adjustments())
    }

    /// An unbacked edit saved without the lamp energy opens as it was; choosing No Backing gives it the glow.
    @Test func anUnbackedEditWithoutLampEnergyChangesOnlyWhenChosen() throws {
        var edit = try JSONDecoder().decode(Adjustments.self, from: Data(#"{"halation": 0.5, "backing": "none"}"#.utf8))
        #expect(!edit.hasAntihalationBacking && edit.highlightEnergyStops == 0)
        edit.hasAntihalationBacking = false
        #expect(edit.highlightEnergyStops == edit.stock.unbackedLampEnergyStops)
    }

    @Test(arguments: [AntihalationBacking.undercoat, .remJet])
    func choosingTheBackingAgainChangesNothing(backing: AntihalationBacking) {
        var edit = Adjustments()
        (edit.backing, edit.highlightEnergyStops) = (backing, 5)
        let before = edit
        edit.hasAntihalationBacking = true
        #expect(edit == before)
    }

    /// The Halation slider's whole travel beside a clipped lamp in a dark photo, in display codes.
    /// Measured red: backed 0.08, unbacked 161.7, unbacked without the lamp energy 1.5.
    @Test func halationShowsOnlyWithoutTheBacking() throws {
        let size = 400
        let photo = Fixtures.image(width: size, height: size, space: DisplayFixtures.displayP3) { x, y in
            hypot(Float(x - size / 2), Float(y - size / 2)) < 6 ? SIMD3(repeating: 1) : SIMD3(repeating: 40.0 / 255)
        }
        let renderer = EmulsionTestCase.sharedRenderer
        let negative = try renderer.materialize(renderer.developer.sceneFromDisplay(photo))
        func travel(_ edit: Adjustments) throws -> SIMD3<Double> {
            var (off, full) = (edit, edit)
            (off.halation, full.halation) = (0, 1)
            let change = zip(
                EmulsionTestCase.codes(try renderer.render(negative, full)), EmulsionTestCase.codes(try renderer.render(negative, off))
            )
            .map { $0 - $1 }
            return change[EmulsionTestCase.pixel(x: 208, y: 200, width: size)]
        }
        var edit = Adjustments.neutral
        let backed = try travel(edit)
        edit.hasAntihalationBacking = false
        let unbacked = try travel(edit)
        edit.highlightEnergyStops = 0
        print("BACKING travel: backed \(backed), unbacked \(unbacked), unbacked without lamp energy \(try travel(edit))")
        #expect(abs(backed.x) < 3)
        #expect(unbacked.x > 30 && unbacked.x > unbacked.y)
    }
}

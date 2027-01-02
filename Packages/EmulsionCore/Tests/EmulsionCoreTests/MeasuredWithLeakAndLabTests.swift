import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// A measured map with main's other film features (MOV-158 merged with MOV-150 and MOV-179): the light leak adds to the
/// true light, and the lab's halation tuning follows the measured glow and return.
struct MeasuredWithLeakAndLabTests {
    private static let renderer = EmulsionTestCase.sharedRenderer

    /// The leak is laid over the true light, as over the developed light without a map; the map still changes the scene.
    @Test func theLeakAddsToTheTrueLight() throws {
        let (estimated, measured) = MeasuredCoreTests.negatives(HighlightTruthScenes.nightLamps())
        var leaky = CuratedLooks.nightGlow
        leaky.lightLeak = 0.6
        var plain = leaky
        plain.lightLeak = 0
        let trueLight = try Self.renderer.exposedScene(measured, plain)

        let exposed = try Kernels.floats(Self.renderer.exposedScene(measured, leaky))
        let expected = try Kernels.floats(
            Self.renderer.kernels.lightLeaked(
                trueLight, model: leaky.model, amount: leaky.lightLeak, variation: leaky.lightLeakVariation))

        #expect(exposed == expected)
        #expect(try exposed != Kernels.floats(trueLight), "the leak adds light")
        #expect(try exposed != Kernels.floats(Self.renderer.exposedScene(estimated, leaky)), "the map still adds light")
    }

    /// A tuning that changes only the return gain leaves the glow as the approved measured glow (its lower bounds raised
    /// by the estimate included), and scales the measured return, not the estimate's.
    @Test func theLabTuningFollowsTheMeasuredGlow() throws {
        // One 5-stop dark frame: the +9 and +10 lamps clip in it too, so the map has lower bounds.
        let scene = HighlightTruthScenes.nightLamps()
        let capture = scene.capture(darkFrames: [5], addsNoise: true)
        let image = MeasuredHalationTests.image(capture.main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
        let estimated = Negative(image: image, contract: .sceneReferred, clipLevel: HighlightTruthScenes.clipLevel)
        let measured = estimated.withHighlightEnergy(capture.map)
        let a = CuratedLooks.nightGlow
        let map = try #require(try Self.renderer.measuredHighlights(of: measured, a))
        let clip = try #require(measured.clipLevel)
        let energy = try #require(Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: clip))
        let highlights = try Self.renderer.kernels.clippedHighlights(of: map.clippedScene, clipLevel: clip, light: map.light)
        let exposed = try Self.renderer.exposedScene(measured, a)
        var tuning = HalationTuning()
        tuning.returnGainStops = 1
        #expect(map.map.hasLowerBounds, "the lower-bound path runs too")
        func glow(_ tuning: HalationTuning, measured: MeasuredHighlights?) throws -> [Float] {
            try Kernels.floats(
                Self.renderer.kernels.halationGlow(
                    of: exposed, model: a.model, saturation: a.printSaturation, estimate: (energy, highlights), measured: measured,
                    tuning: tuning))
        }

        #expect(try glow(tuning, measured: map) == glow(.approved, measured: map))
        #expect(try glow(tuning, measured: map) != glow(tuning, measured: nil), "the tuned glow reads the map")
        let measuredReturn = Self.renderer.maxReturn(for: measured, a)
        #expect(measuredReturn == Self.renderer.measuredMaxReturn && Self.renderer.maxReturn(for: estimated, a) == Halation.maxReturn)
        func k(_ tuning: HalationTuning) -> Float {
            Float(Halation.kernelArguments(for: a.model, amount: 1, backing: .unbacked, maxReturn: measuredReturn, tuning: tuning)[0].x)
        }
        #expect(k(tuning) == 2 * k(.approved))
    }
}

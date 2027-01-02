import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Halation of a lamp brighter than the darkest dark frame holds (MOV-204): lifted where that frame saturated, and only
/// there; the film's own exposure keeps the measured light.
@Suite(.serialized)
struct SaturatedLampHalationTests {
    private static let scene = HighlightTruthScenes.nightSaturatedLamps()
    private static let clip = HighlightTruthScenes.clipLevel

    private static func negative(_ map: HighlightEnergyMap?) -> Negative {
        let main = scene.capture(darkFrames: [5, 10], addsNoise: false).main
        let image = MeasuredHalationTests.image(main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
        let plain = Negative(image: image, contract: .sceneReferred, clipLevel: clip)
        return map.map { plain.withHighlightEnergy($0) } ?? plain
    }

    /// `map` from another source or with another ceiling.
    private static func map(
        _ map: HighlightEnergyMap, source: HighlightEnergyMap.Source, ceilingStops: Double? = nil
    ) -> HighlightEnergyMap {
        HighlightEnergyMap(
            width: map.width, height: map.height, imageWidth: map.imageWidth, imageHeight: map.imageHeight, values: map.values,
            source: source, ceilingStops: ceilingStops ?? map.ceilingStops, clippedShare: map.clippedShare,
            lowerBoundShare: map.lowerBoundShare,
            unmatchedShare: map.unmatchedShare)
    }

    /// The light the film and halation read, pixels bottom row first.
    private static func lights(_ map: HighlightEnergyMap) throws -> (film: [SIMD3<Double>], halation: [SIMD3<Double>]) {
        let renderer = EmulsionTestCase.sharedRenderer
        let measured = try #require(try renderer.measuredHighlights(of: negative(map), CuratedLooks.nightGlow.clamped()))
        let film = try renderer.kernels.trueLight(measured)
        return (Fixtures.linear(film), Fixtures.linear(try renderer.kernels.halationLight(of: film, measured)))
    }

    private static func energy(_ light: [SIMD3<Double>], in region: HighlightTruthScenes.Region) -> Double {
        region.y.reduce(0) { sum, y in
            region.x.reduce(sum) { $0 + light[(scene.height - 1 - y) * scene.width + $1].max() }
        }
    }

    @Test func saturatedLampIsLiftedAndTheWindowIsNot() throws {
        let map = Self.scene.capture(darkFrames: [5, 10], addsNoise: false).map
        let (film, halation) = try Self.lights(map)
        let (lamp, window) = (Self.scene.regions[0], Self.scene.regions[2])
        let truth = (0..<film.count).map { i -> SIMD3<Double> in
            SIMD3(Self.scene.truth[(Self.scene.height - 1 - i / Self.scene.width) * Self.scene.width + i % Self.scene.width])
        }
        let trueEnergy = Self.energy(truth, in: lamp)
        let read = log2(Self.energy(film, in: lamp) / trueEnergy)
        let lifted = log2(Self.energy(halation, in: lamp) / trueEnergy)
        print(String(format: "MEASURED lamp energy against the truth: read %+.2f stops, halation %+.2f stops", read, lifted))
        #expect(lifted > read + 0.7 && lifted < 0.1)
        for y in window.y {
            for x in window.x {
                let i = (Self.scene.height - 1 - y) * Self.scene.width + x
                #expect(halation[i] == film[i])
            }
        }
    }

    @Test func liftMatchesItsMirror() throws {
        let map = Self.scene.capture(darkFrames: [5, 10], addsNoise: false).map
        let (film, halation) = try Self.lights(map)
        let energy = Halation.clippedRange(clipLevel: Self.clip)
        let main = Self.scene.capture(darkFrames: [5, 10], addsNoise: false).main
        var (worst, lifted) = (0.0, 0)
        // The map's block is 1 at this size, so each pixel samples its own cell.
        #expect(map.block == 1)
        for y in Self.scene.regions[0].y {
            for x in Self.scene.regions[0].x {
                let i = (Self.scene.height - 1 - y) * Self.scene.width + x
                let cell = map.cell(atPixelX: x, y: y)
                let missed = Halation.addedLight(
                    clippedLight: Halation.clippedLight(SIMD3(main[y * Self.scene.width + x]), energy: energy),
                    measuredLight: Halation.saturatedLift(cell.light, lowerBoundShare: cell.lowerBoundShare),
                    lightTransform: Self.clip * matrix_identity_double3x3, energy: energy)
                if missed.max() > 0 { lifted += 1 }
                worst = max(worst, MeasuredHalationTests.relativeError(halation[i], Halation.trueLight(film[i], added: missed)))
            }
        }
        print(String(format: "MEASURED lift against its mirror: %d lifted pixels, relative error %.1e", lifted, worst))
        #expect(lifted > 15 && worst < 1e-4)
    }

    @Test(arguments: [(HighlightEnergyMap.Source.gainMap, 10.0), (.darkFrame, 3)])
    func lowerBoundsOutsideTheFitAreNotLifted(source: HighlightEnergyMap.Source, ceilingStops: Double) throws {
        let map = Self.map(
            Self.scene.capture(darkFrames: [5, 10], addsNoise: false).map, source: source, ceilingStops: ceilingStops)
        #expect(map.hasLowerBounds)
        let (film, halation) = try Self.lights(map)
        #expect(film == halation)
    }

    /// Lights with no counterpart (light 0, share 1) keep the unmatched policy's estimate, unlifted.
    @Test func unmatchedCellsAreNotLifted() throws {
        let map = Self.scene.capture(darkFrames: [5, 10], addsNoise: false).map
        let unmatched = HighlightEnergyMap(
            width: map.width, height: map.height, imageWidth: map.imageWidth, imageHeight: map.imageHeight,
            values: map.values.indices.map { $0 % 4 == 3 ? 1 : 0 }, source: .darkFrame, ceilingStops: map.ceilingStops,
            clippedShare: map.clippedShare, lowerBoundShare: 0, unmatchedShare: 1)
        #expect(unmatched.liftsSaturatedLight)
        let (film, halation) = try Self.lights(unmatched)
        #expect(film == halation)
    }

    /// A preview adds the full size's light to halation, as `MeasuredPreviewConservationTests` checks for the film.
    @Test func previewsLiftTheFullSizeLight() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let full = Self.negative(Self.scene.capture(darkFrames: [5, 10], addsNoise: false).map)
        let light = try #require(try renderer.measureClippedLight(of: full))
        let added = try [1, 2, 4].map { factor -> SIMD3<Double> in
            let preview = try renderer.preview(full, longestEdge: CGFloat(Self.scene.width / factor), clippedLight: light)
            let measured = try #require(try renderer.measuredHighlights(of: preview, CuratedLooks.nightGlow.clamped()))
            let film = try renderer.kernels.trueLight(measured)
            let halation = try renderer.kernels.halationLight(of: film, measured)
            let area = pow(Double(Self.scene.width) / preview.image.extent.width, 2)
            return
                (MeasuredPreviewConservationTests.sum(try Kernels.floats(halation))
                - MeasuredPreviewConservationTests.sum(try Kernels.floats(film))) * area
        }
        for preview in added.dropFirst() {
            #expect(simd_reduce_max(simd_abs((preview - added[0]) / added[0])) < MeasuredPreviewConservationTests.tolerance)
        }
    }

    /// Rims in display codes, printed for the PR: the compact lamp's grows; the globe's bulb is out of halation's reach of
    /// its edge, so its rim is its glass's, as the window's. Codes compress near
    /// white, so the rim grows less than the light.
    @Test(arguments: ["Night Glow", "Tungsten 800"])
    func rimGrowsWhereTheBulbReachesTheEdge(look: String) throws {
        var a = look == "Night Glow" ? CuratedLooks.nightGlow : CuratedLooks.tungsten800
        a.grain = 0
        let map = Self.scene.capture(darkFrames: [5, 10], addsNoise: false).map
        let before = try MeasuredHalationOutcomeTests.rims(Self.negative(Self.map(map, source: .gainMap)), a, scene: Self.scene)
        let after = try MeasuredHalationOutcomeTests.rims(Self.negative(map), a, scene: Self.scene)
        let estimate = try MeasuredHalationOutcomeTests.rims(Self.negative(nil), a, scene: Self.scene)
        for (i, region) in Self.scene.regions.enumerated() {
            print(
                String(
                    format: "MEASURED rim %@ / %@: %.1f before, %.1f after, %.1f estimate path", look, region.name, before[i], after[i],
                    estimate[i]))
        }
        #expect(after[0] > before[0] * 1.1)
        #expect(abs(after[1] - before[1]) < 0.5 && abs(after[2] - before[2]) < 0.5)
    }

    /// Opt-in proof for the PR: the scene four times larger, before and after, as PNGs in `EMULSION_MOV204_PROOF_DIR`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_MOV204_PROOF_DIR"] != nil))
    func writesBeforeAndAfter() throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["EMULSION_MOV204_PROOF_DIR"]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let large = Self.scene.upsampled(by: 4)
        let capture = large.capture(darkFrames: [5, 10], addsNoise: true)
        let image = MeasuredHalationTests.image(capture.main, width: large.width, height: large.height, space: Fixtures.linearSRGB)
        let negative = Negative(image: image, contract: .sceneReferred, clipLevel: Self.clip)
        for (name, look) in [("night-glow", CuratedLooks.nightGlow), ("tungsten-800", CuratedLooks.tungsten800)] {
            for (step, map) in [("before", Self.map(capture.map, source: .gainMap)), ("after", capture.map)] {
                let render = try EmulsionTestCase.sharedRenderer.render(negative.withHighlightEnergy(map), look)
                try EmulsionTestCase.writePNG(render, to: directory.appending(path: "\(name)-\(step).png"))
            }
        }
    }
}

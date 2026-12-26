import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

extension Negative {
    /// The same preview, never keeping a halation glow, so every render of it builds one.
    var withoutGlowCache: Negative { with(image: image, clippedHighlights: clippedHighlights) }
}

/// A preview keeps its rendered halation glow between edits that don't change it (MOV-187), and no render shows it.
struct HalationGlowCacheTests {
    typealias Edit = @Sendable (inout Adjustments) -> Void
    private static let renderer = EmulsionTestCase.sharedRenderer

    /// A dim colored scene with lamps clipped at 2: under the 40 µm grid's resolution at 240 px, over it at 1600 px.
    private static func preview(width: Int, contract: InputContract = .sceneReferred) throws -> Negative {
        let height = width * 2 / 3
        let scene = Fixtures.image(width: width, height: height, space: SceneFixtures.linearP3) { x, y in
            let (u, v) = (Float(x) / Float(width), Float(y) / Float(height))
            if hypot(u - 0.3, (v - 0.5) / 1.5) < 0.03 { return SIMD3(2, 2, 2) }
            if hypot(u - 0.75, (v - 0.4) / 1.5) < 0.01 { return SIMD3(2, 1.4, 0.7) }
            return SIMD3(0.05 + 0.3 * u, 0.08 + 0.1 * v, 0.2 - 0.15 * u)
        }
        return try renderer.materialize(Negative(image: scene, contract: contract, clipLevel: 2))
    }

    /// The render's half-float pixels, rendered as the app does, read back exactly.
    private static func pixels(_ negative: Negative, _ a: Adjustments, tuning: LabTuning = .approved) throws -> [Float] {
        Kernels.floats(try renderer.materialized(try renderer.render(negative, a, tuning: tuning)))
    }

    private static let editsThatKeepTheGlow: [(name: String, edit: Edit)] = [
        ("exposure", { $0.exposure = 0.7 }), ("warmth", { $0.warmth = 0.4 }), ("tint", { $0.tint = -0.3 }),
        ("highlights", { $0.highlights = 0.4 }), ("shadows", { $0.shadows = 0.3 }), ("grain", { $0.grain = 0.8 }),
        ("seed", { $0.seed = 77 }), ("halation", { $0.halation = 1 }),
        ("backing", { $0.backing = $0.backing == .unbacked ? .remJet : .unbacked }),
        ("rating", { $0.ratingStops = 1 }), ("scan toning", { $0.scanToning = 0.4 }), ("paper", { $0.printMaterial = .paper }),
    ]
    private static let editsThatChangeTheGlow: [(name: String, edit: Edit)] = [
        ("color", { $0.color = 0.6 }), ("stock", { $0.stock = $0.stock == .standard ? .tungsten : .standard }),
        ("clipped-highlight estimate", { $0.highlightEnergyStops = 4 }), ("light leak", { $0.lightLeak = 0.7 }),
        ("color mixer", { $0.colorMixer[.orange].saturation = -1 }),
        (
            "light leak variation",
            {
                $0.lightLeak = 0.7
                $0.lightLeakVariation = 3
            }
        ),
    ]

    @Test(arguments: [240, 1600], [InputContract.sceneReferred, .displayReferred])
    func editsThatKeepTheGlowReuseItBitForBit(width: Int, contract: InputContract) throws {
        var leaked = CuratedLooks.tungsten800
        leaked.lightLeak = 0.7
        var mixed = CuratedLooks.tungsten800
        mixed.colorMixer[.orange] = .init(hue: 0.5, saturation: 0.6, luminance: -0.4)
        for look in [CuratedLooks.tungsten800, leaked, mixed, Adjustments()] {
            let preview = try Self.preview(width: width, contract: contract)
            let reference = preview.withoutGlowCache
            let cache = try #require(preview.glowCache)
            let base = try Self.pixels(reference, look)
            #expect(try Self.pixels(preview, look) == base, "first render")
            #expect(try Self.pixels(preview, look) == base, "the render that keeps the glow")
            #expect(cache.holdsGlow && cache.reuseCount == 0)
            for (index, (name, edit)) in Self.editsThatKeepTheGlow.enumerated() {
                var a = look
                edit(&a)
                let expected = try Self.pixels(reference, a)
                #expect(expected != base, "\(name) changes the picture")
                #expect(try Self.pixels(preview, a) == expected, "\(name)")
                #expect(cache.reuseCount == index + 1, "\(name) reuses the glow")
            }
        }
    }

    @Test func editsThatChangeTheGlowRebuildIt() throws {
        let preview = try Self.preview(width: 1600)
        let reference = preview.withoutGlowCache
        let cache = try #require(preview.glowCache)
        let look = CuratedLooks.tungsten800
        for (name, edit) in Self.editsThatChangeTheGlow {
            for _ in 0..<2 { _ = try Self.pixels(preview, look) }
            #expect(cache.holdsGlow)
            let reuses = cache.reuseCount
            var a = look
            edit(&a)
            let expected = try Self.pixels(reference, a)
            #expect(try Self.pixels(preview, a) == expected, "\(name)")
            #expect(cache.reuseCount == reuses && !cache.holdsGlow, "\(name) drops the old glow")
            #expect(try Self.pixels(preview, a) == expected, "\(name), kept")
            #expect(try Self.pixels(preview, a) == expected, "\(name), reused")
            #expect(cache.reuseCount == reuses + 1)
        }
    }

    /// The editor attaches the photo's highlight map to its preview for every render, so the glow is shared across
    /// attachments of one map, and another map or white balance transform rebuilds it.
    @Test func aMeasuredMapSharesTheGlowUntilItChanges() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let captures = [scene.capture(darkFrames: [5], addsNoise: true), scene.capture(darkFrames: [5, 10], addsNoise: true)]
        let preview = try Self.renderer.materialize(
            Negative(
                image: SimulatedFrames.image(captures[0].main, scene: scene), contract: .sceneReferred,
                clipLevel: HighlightTruthScenes.clipLevel))
        let cache = try #require(preview.glowCache)
        let look = CuratedLooks.nightGlow
        let warmer = WhiteBalanceTransform(
            matrix: simd_double3x3(diagonal: SIMD3(1.3, 1, 0.6)), form: .coneDiagonal, residual: 0, coneDiagonalResidual: 0,
            freeResidual: 0, conditioning: 1, sampleCount: 1)
        #expect(captures[0].map.hasLowerBounds, "the estimate raises the map's lower bounds, so that path runs too")
        for (map, transform) in [(nil, nil), (captures[0].map, nil), (captures[1].map, nil), (captures[1].map, warmer)] {
            let reuses = cache.reuseCount
            let expected = try Self.pixels(preview.withHighlightEnergy(map, whiteBalanceTransform: transform).withoutGlowCache, look)
            for render in ["first", "kept", "reused"] {
                let attached = preview.withHighlightEnergy(map, whiteBalanceTransform: transform)
                #expect(try Self.pixels(attached, look) == expected, "\(render)")
            }
            #expect(cache.reuseCount == reuses + 1)
        }
    }

    @Test func aMapsDigestCoversItsLightSourceAndCeilings() throws {
        func map(
            light: Float = 3, source: HighlightEnergyMap.Source = .darkFrame, ceilingStops: Double = 5, lowerBoundCeiling: [Float]? = nil
        ) -> HighlightEnergyMap {
            HighlightEnergyMap(
                width: 1, height: 1, imageWidth: 1, imageHeight: 1, values: [light, 2, 1, 0.5], source: source, ceilingStops: ceilingStops,
                clippedShare: 1, lowerBoundShare: 0.5, unmatchedShare: 0, lowerBoundCeilingStops: lowerBoundCeiling)
        }
        #expect(map().digest == map().digest)
        for other in [map(light: 4), map(source: .gainMap), map(ceilingStops: 6), map(lowerBoundCeiling: [2])] {
            #expect(other.digest != map().digest)
        }
    }

    @Test func theLabTuningRebuildsTheGlow() throws {
        let preview = try Self.preview(width: 1600)
        let cache = try #require(preview.glowCache)
        let look = CuratedLooks.tungsten800
        for _ in 0..<2 { _ = try Self.pixels(preview, look) }
        var tuning = LabTuning.approved
        tuning.halation.baseThicknessMillimetres = 0.18
        let expected = try Self.pixels(preview.withoutGlowCache, look, tuning: tuning)
        for _ in 0..<3 { #expect(try Self.pixels(preview, look, tuning: tuning) == expected) }
        #expect(cache.reuseCount == 1)
    }

    /// A thumbnail is rendered once and a Color drag never repeats a glow: neither renders one into a buffer.
    @Test func aGlowRenderedOnceIsNotKept() throws {
        let preview = try Self.preview(width: 240)
        let cache = try #require(preview.glowCache)
        for color in [0, 0.1, 0.2] {
            var a = CuratedLooks.tungsten800
            a.color = color
            _ = try Self.renderer.render(preview, a)
            #expect(!cache.holdsGlow)
        }
    }

    @Test func aGlowBelongsToOnePreview() throws {
        let preview = try Self.preview(width: 1600)
        let light = try #require(try Self.renderer.measureClippedLight(of: preview))
        let attached = try Self.renderer.attaching(light, to: preview)
        #expect(attached.glowCache != nil && attached.glowCache !== preview.glowCache, "the attached light changes the glow")
        #expect(preview.resized(longestEdge: 800).glowCache == nil)
    }

    /// Exports render a develop that was never materialized, and viewfinder frames are never developed.
    @Test func exportsAndViewfinderFramesKeepNoGlow() throws {
        let file = RAWDevelopChart.dng(.bayerRGGB, chart: RAWDevelopChart.chart(cell: 64))
        #expect(try Self.renderer.developer.develop(file, maxDimension: nil).glowCache == nil)
        let frame = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
        #expect(Self.renderer.developer.viewfinderNegative(from: frame).glowCache == nil)
    }
}

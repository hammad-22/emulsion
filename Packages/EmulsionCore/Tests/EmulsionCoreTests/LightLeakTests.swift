import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The light leak (MOV-150): extra exposure from the film's edges, procedural and seeded, the same at every resolution.
struct LightLeakTests {
    /// The leak alone: its kernel over black, read back as linear P3.
    static func leakLight(width: Int, height: Int, amount: Double, variation: Int, model: FilmModel = FilmLook.stock) throws
        -> [SIMD3<Double>]
    {
        let black = SceneFixtures.flat(0, width: width, height: height)
        let leaked = try EmulsionTestCase.kernels.lightLeaked(black, model: model, amount: amount, variation: variation)
        return Fixtures.encodedFloats(leaked, space: SceneFixtures.linearP3)
    }

    /// The first variation whose shape satisfies `condition`.
    static func variation(where condition: (LightLeak.Shape) -> Bool) throws -> Int {
        try #require((0..<1000).first { condition(LightLeak.Shape(variation: $0)) })
    }

    static let fogVariation = Result { try variation { $0.fog.x > 0 && $0.edge == .zero } }
    static let bandVariation = Result { try variation { $0.bands[1].z > 0 && $0.edge == .zero } }

    @Test(arguments: [(160, 96), (96, 160)], [1, 2, 3, 4, 5, 6])
    func kernelMatchesItsMirror(size: (Int, Int), variation: Int) throws {
        let (width, height) = size
        let amount = 0.6
        let measured = try Self.leakLight(width: width, height: height, amount: amount, variation: variation)
        let shape = LightLeak.Shape(variation: variation)
        let light = LightLeak.light(for: FilmLook.stock, amount: amount)
        var worst = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let u = SIMD2((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height))
                let point = LightLeak.framePoint(u, width: Double(width), height: Double(height))
                let expected = light * LightLeak.field(at: point, shape: shape, variation: variation)
                let error = simd_reduce_max(simd_abs(measured[y * width + x] - expected) / (simd_abs(expected) + 1e-3))
                worst = max(worst, error)
            }
        }
        // Half-float working space: 2^-11 relative, plus float arithmetic in the kernel.
        #expect(worst < 2e-3, "variation \(variation) \(width)×\(height): worst relative error \(worst)")
    }

    /// Amount 0 is no leak at all: the exposed scene is the developed light itself, whatever the variation.
    @Test func offLeavesTheSceneUntouched() throws {
        let negative = Negative(image: SceneFixtures.flat(0.18, width: 64, height: 48), contract: .sceneReferred)
        var a = CuratedLooks.tungsten800
        a.lightLeakVariation = 12345
        #expect(try EmulsionTestCase.sharedRenderer.exposedScene(negative, a) === negative.image)
    }

    @Test func eachVariationRepeatsAndVariationsDiffer() throws {
        let fields = try (0..<8).map { try Self.leakLight(width: 120, height: 80, amount: 0.6, variation: $0) }
        #expect(try Self.leakLight(width: 120, height: 80, amount: 0.6, variation: 3) == fields[3])
        for i in fields.indices {
            for j in fields.indices where j > i {
                let difference = zip(fields[i], fields[j]).map { simd_reduce_max(simd_abs($0 - $1)) }.reduce(0, +) / Double(fields[i].count)
                #expect(difference > 0.01, "variations \(i) and \(j) differ by \(difference) on average")
            }
        }
    }

    /// Every variation has a leak; edge glow alone, bands and fog come in about the designed shares (0.5, 0.3, 0.2).
    @Test func everyVariationHasALeakInTheDesignedShares() {
        let shapes = (0..<2000).map { LightLeak.Shape(variation: $0) }
        #expect(shapes.allSatisfy { $0.edge.x > 0 || $0.edge.y > 0 || $0.bands[0].z > 0 || $0.fog.x > 0 })
        let share = { (condition: (LightLeak.Shape) -> Bool) in Double(shapes.filter(condition).count) / Double(shapes.count) }
        #expect(abs(share { $0.bands[0].z > 0 } - LightLeak.bandShare) < 0.04)
        #expect(abs(share { $0.fog.x > 0 } - (1 - LightLeak.bandShare - LightLeak.edgeGlowOnlyShare)) < 0.04)
        #expect(abs(share { $0.fog.x == 0 && $0.bands[0].z == 0 } - LightLeak.edgeGlowOnlyShare) < 0.04)
        for shape in shapes {
            for band in shape.bands where band.z > 0 { #expect(LightLeak.bandHalfWidth.contains(band.y)) }
            if shape.fog.x > 0 { #expect(LightLeak.fogDepth.contains(shape.fog.z) && [0, 1].contains(shape.fog.y)) }
        }
    }

    /// A preview and a full-size render place the same leak: each preview pixel's centre is the centre of a full-size
    /// pixel three times finer, and the two agree to half-float rounding.
    @Test(arguments: [1, 2, 3, 4])
    func previewAndFullSizeGetTheSameLeak(variation: Int) throws {
        let (width, height, factor) = (200, 150, 3)
        let preview = try Self.leakLight(width: width, height: height, amount: 0.8, variation: variation)
        let full = try Self.leakLight(width: width * factor, height: height * factor, amount: 0.8, variation: variation)
        var worst = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let small = preview[y * width + x]
                let large = full[(y * factor + 1) * width * factor + x * factor + 1]
                worst = max(worst, simd_reduce_max(simd_abs(small - large) / (simd_abs(large) + 1e-3)))
            }
        }
        #expect(worst < 2e-3, "worst relative difference \(worst)")
    }

    /// The leak is red-heavy exposure, so the print goes red-orange where it is faint and lighter, toward white, where
    /// it is strong (measured on Tungsten 800 at amount 1 over a dark scene: (88, 48, 30) at the fog's boundary,
    /// (260, 198, 157) at its edge; highlight chroma retention keeps the core from reaching white, docs/ENGINE.md).
    @Test func faintLeaksAreRedAndStrongOnesLighter() throws {
        let variation = try Self.fogVariation.get()
        let shape = LightLeak.Shape(variation: variation)
        var look = CuratedLooks.tungsten800
        (look.grain, look.halation, look.lightLeak, look.lightLeakVariation) = (0, 0, 1, variation)
        let (width, height) = (300, 200)
        let codes = EmulsionTestCase.codes(try EmulsionTestCase.render(SceneFixtures.flat(0.02, width: width, height: height), look))
        let profile = (0..<width).map { codes[height / 2 * width + (shape.fog.y < 0.5 ? $0 : width - 1 - $0)] }
        let background = try #require(profile.last)
        let strong = profile[0]
        let faint = try #require(profile.first { $0.x - background.x < 80 && $0.x - background.x > 40 })
        #expect(faint.x > 1.5 * faint.y && faint.y > faint.z, "faint \(faint)")
        #expect(strong.min() > 150 && strong.z / strong.x > 1.5 * faint.z / faint.x, "strong \(strong), faint \(faint)")
    }

    /// A finished picture with a leak stays a picture: finite, inside the display range, the leak visible where it is.
    @Test func displayReferredPhotosTakeALeakSensibly() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let picture = DisplayFixtures.proofChart()
        let negative = try renderer.materialize(try renderer.developer.sceneFromDisplay(picture))
        let variation = try Self.fogVariation.get()
        var leaked = Adjustments.neutral
        (leaked.lightLeak, leaked.lightLeakVariation) = (1, variation)
        let before = EmulsionTestCase.codes(try renderer.render(negative, .neutral))
        let after = EmulsionTestCase.codes(try renderer.render(negative, leaked))
        #expect(after.allSatisfy { $0.min() >= -0.5 && $0.max() <= 255.5 && $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        let width = Int(picture.extent.width)
        let enteringEnd = LightLeak.Shape(variation: variation).fog.y < 0.5 ? 0 : width - 1
        let gray = DisplayFixtures.grayRow * width
        #expect(
            after[gray + enteringEnd].x > before[gray + enteringEnd].x + 20, "\(before[gray + enteringEnd]) → \(after[gray + enteringEnd])")
        #expect(zip(before, after).map { $1.x - $0.x }.min() ?? 0 > -1, "a leak only adds light")
    }
}

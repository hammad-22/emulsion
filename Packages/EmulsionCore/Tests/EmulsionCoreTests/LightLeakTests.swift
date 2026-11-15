import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The light leak (MOV-150): causes drawn from a table, seeded, placed in frame millimetres, coloured by the film.
struct LightLeakTests {
    /// The leak alone: its kernel over black, read back as linear P3.
    static func leakLight(width: Int, height: Int, amount: Double, variation: Int, model: FilmModel = FilmLook.tungstenStock) throws
        -> [SIMD3<Double>]
    {
        let black = SceneFixtures.flat(0, width: width, height: height)
        let leaked = try EmulsionTestCase.kernels.lightLeaked(black, model: model, amount: amount, variation: variation)
        return Fixtures.encodedFloats(leaked, space: SceneFixtures.linearP3)
    }

    /// The first variation whose primary cause is `cause` on a 4:3 frame.
    static func variation(of cause: String) throws -> Int {
        try #require((0..<5000).first { LightLeak.records(variation: $0, aspect: 0.75).first?.cause == cause }, "no \(cause)")
    }

    @Test(arguments: [(160, 120), (120, 160)], [0, 1, 2, 3, 4, 5, 6, 7])
    func kernelMatchesItsMirror(size: (Int, Int), variation: Int) throws {
        let (width, height) = size
        let amount = 0.8
        let measured = try Self.leakLight(width: width, height: height, amount: amount, variation: variation)
        let aspect = Double(min(width, height)) / Double(max(width, height))
        let records = LightLeak.records(variation: variation, aspect: aspect)
        let lights = LightLeak.Side.allCases.map { LightLeak.light($0, for: FilmLook.tungstenStock, amount: amount) }
        let scale = lights.map { simd_reduce_max(simd_abs($0)) }.max() ?? 1
        var worst = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let u = SIMD2((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height))
                let f = LightLeak.field(
                    at: LightLeak.framePoint(u, width: Double(width), height: Double(height)), records: records, variation: variation)
                let expected = lights[0] * f.x + lights[1] * f.y + lights[2] * f.z
                let error = simd_reduce_max(simd_abs(measured[y * width + x] - expected) / (simd_abs(expected) + 1e-3 * scale))
                worst = max(worst, error)
            }
        }
        // Half-float working space (2^-11 relative), float arithmetic, and sub-pixel edges (piping is 0.05 mm sharp).
        #expect(worst < 5e-3, "variation \(variation) \(width)×\(height): worst relative error \(worst)")
    }

    /// Amount 0 is no leak at all: the exposed scene is the developed light itself, whatever the variation.
    @Test func offLeavesTheSceneUntouched() throws {
        let negative = Negative(image: SceneFixtures.flat(0.18, width: 64, height: 48), contract: .sceneReferred)
        var a = CuratedLooks.tungsten800
        a.lightLeakVariation = 12345
        #expect(try EmulsionTestCase.sharedRenderer.exposedScene(negative, a) === negative.image)
    }

    @Test func eachVariationRepeatsAndVariationsDiffer() throws {
        let fields = try (0..<8).map { try Self.leakLight(width: 120, height: 90, amount: 0.6, variation: $0) }
        #expect(try Self.leakLight(width: 120, height: 90, amount: 0.6, variation: 3) == fields[3])
        for i in fields.indices {
            for j in fields.indices where j > i { #expect(fields[i] != fields[j], "variations \(i) and \(j) are the same") }
        }
    }

    /// Every variation has a cause, chosen in its table weight's share; loading causes only at the ends of the roll.
    @Test func causesComeInTheirShares() {
        let primaries = (0..<6000).compactMap { LightLeak.records(variation: $0, aspect: 0.75).first?.cause }
        #expect(primaries.count == 6000)
        let anywhere = LightLeak.causes.filter { $0.rollEnds == nil }
        let total = anywhere.map(\.weight).reduce(0, +)
        let middle = (0..<6000).filter { v in
            let roll = LightLeak.hash(0, lane: LightLeak.parameterLane, variation: v)
            return roll > 0.08 && roll < 0.92
        }.compactMap { LightLeak.records(variation: $0, aspect: 0.75).first?.cause }
        #expect(!middle.contains { $0.hasPrefix("loading") })
        for cause in anywhere {
            let share = Double(middle.filter { $0 == cause.name }.count) / Double(middle.count)
            #expect(abs(share - cause.weight / total) < 0.03, "\(cause.name): \(share) vs \(cause.weight / total)")
        }
        #expect(primaries.contains("loading band") && primaries.contains("loading fog"))
    }

    /// A wound-roll leak repeats every π·d of film, d 11–22 mm: at most two bands on a 36 mm frame.
    @Test func woundRollBandsRepeatAtTheRollCircumference() throws {
        for variation in (0..<3000) {
            for r in LightLeak.records(variation: variation, aspect: 0.75) where r.cause == "wound roll" {
                #expect((Double.pi * 11...Double.pi * 22).contains(r.period))
            }
        }
    }

    /// A preview and a full-size render place the same leak: each preview pixel's centre is the centre of a full-size
    /// pixel three times finer.
    @Test(arguments: [0, 1, 2, 3])
    func previewAndFullSizeGetTheSameLeak(variation: Int) throws {
        let (width, height, factor) = (200, 150, 3)
        let preview = try Self.leakLight(width: width, height: height, amount: 0.8, variation: variation)
        let full = try Self.leakLight(width: width * factor, height: height * factor, amount: 0.8, variation: variation)
        let scale = simd_reduce_max(simd_abs(LightLeak.light(.back, for: FilmLook.tungstenStock, amount: 0.8)))
        var worst = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let small = preview[y * width + x]
                let large = full[(y * factor + 1) * width * factor + x * factor + 1]
                worst = max(worst, simd_reduce_max(simd_abs(small - large) / (simd_abs(large) + 1e-3 * scale)))
            }
        }
        #expect(worst < 5e-3, "worst relative difference \(worst)")
    }

    /// Back-side light is red-heavy layer exposure, so the print is red where faint and cream at the core of a strong fog
    /// (Tungsten 800 at amount 1 over a dark scene; owner's leaks: faint hue 26–39°, fog core L* 87–90, C* 24–32).
    @Test func faintLeaksAreRedAndStrongCoresCream() throws {
        let variation = try Self.variation(of: "loading fog")
        let fog = try #require(LightLeak.records(variation: variation, aspect: 0.75).first)
        var look = CuratedLooks.tungsten800
        (look.grain, look.halation, look.lightLeak, look.lightLeakVariation) = (0, 0, 1, variation)
        let (width, height) = (360, 270)
        let codes = RegressionImage(rendering: try EmulsionTestCase.render(SceneFixtures.flat(0.005, width: width, height: height), look))
            .encoded
        // Fixture rows are bottom-first; RegressionImage is top-first, so the middle row is the same either way.
        let enteringFromLeft = fog.normal.x < 0
        let row = (0..<width).map { codes[height / 2 * width + (enteringFromLeft ? $0 : width - 1 - $0)] }.map(
            ColorDifference.lab(fromDisplayP3:))
        let core = row[2]
        let faint = try #require(row.first { $0.x < 30 && $0.x > 15 })
        let hue = { (lab: SIMD3<Double>) in atan2(lab.z, lab.y) * 180 / .pi }
        print("leak core", core, "faint", faint)
        #expect(hue(faint) < 50 && hypot(faint.y, faint.z) > 30, "faint \(faint)")
        #expect(core.x > 80 && hypot(core.y, core.z) < 45, "core \(core)")
    }

    /// A finished picture with a leak stays a picture: finite, inside the display range, the leak only adds light.
    @Test func displayReferredPhotosTakeALeakSensibly() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let negative = try renderer.materialize(try renderer.developer.sceneFromDisplay(DisplayFixtures.proofChart()))
        var leaked = Adjustments.neutral
        (leaked.lightLeak, leaked.lightLeakVariation) = (1, try Self.variation(of: "loading fog"))
        let before = EmulsionTestCase.codes(try renderer.render(negative, .neutral))
        let after = EmulsionTestCase.codes(try renderer.render(negative, leaked))
        #expect(after.allSatisfy { $0.min() >= -0.5 && $0.max() <= 255.5 && $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        #expect(zip(before, after).map { $1.x - $0.x }.max() ?? 0 > 20, "the leak shows")
        #expect(zip(before, after).map { $1.x - $0.x }.min() ?? 0 > -1, "a leak only adds light")
    }
}

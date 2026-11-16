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
        let peak = LightLeak.peakExposure(amount: amount)
        let scale = simd_reduce_max(simd_abs(LightLeak.light(SIMD3(1, 0, 0), for: FilmLook.tungstenStock, amount: amount)))
        var worst = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let u = SIMD2((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height))
                let point = LightLeak.framePoint(u, width: Double(width), height: Double(height))
                let f = LightLeak.field(at: point, records: records, variation: variation, peak: peak)
                let expected: SIMD3<Double> = LightLeak.light(f, for: FilmLook.tungstenStock, amount: amount)
                let difference: SIMD3<Double> = simd_abs(measured[y * width + x] - expected)
                let tolerance: SIMD3<Double> = simd_abs(expected) + SIMD3(repeating: 1e-3 * scale)
                worst = max(worst, simd_reduce_max(difference / tolerance))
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
        let scale = simd_reduce_max(simd_abs(LightLeak.light(SIMD3(1, 0, 0), for: FilmLook.tungstenStock, amount: 0.8)))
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

    /// Faint back-side light exposes the red layer only, so the print is deep red where a leak fades; strong cores
    /// reach yellow-cream (Tungsten 800 at amount 1 over a dark scene; owner's leaks: faint hue 26–39°, fog core
    /// L* 87–90, C* 24–32, h 84–88°).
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
        #expect(hue(faint) < 42 && faint.y > 25, "faint \(faint)")
        #expect(core.x > 85 && hypot(core.y, core.z) < 45 && hue(core) > 70, "core \(core)")
    }

    static var fogs: [(variation: Int, record: LightLeak.Record)] {
        (0..<5000).compactMap { v in
            LightLeak.records(variation: v, aspect: 0.75).first.flatMap { $0.cause == "loading fog" ? (v, $0) : nil }
        }.prefix(15).map { $0 }
    }

    /// The fog is one body from its entry edge with no holes or detached islands: along every line across the
    /// boundary (along its normal, at a fixed place along it) its brightness never rises moving away from the edge, so
    /// each level is an interval from the edge.
    @Test func fogIsOneBodyWithoutHolesOrIslands() {
        for (variation, record) in Self.fogs {
            let tangent = LightLeak.tangent(record.normal)
            for along in stride(from: -5.0, through: 40.0, by: 0.1) {
                var last = Double.infinity
                for step in 0...720 {
                    // d = n·p − c runs from the source edge (d = source) inward.
                    let d = record.source - Double(step) * 0.05
                    let p = along * tangent + (record.offset + d) * record.normal
                    let f = LightLeak.field(at: p, records: [record], variation: variation, peak: 1).x
                    #expect(f <= last + 1e-12, "variation \(variation): brighter at d \(d) mm, along \(along) mm")
                    if f > last + 1e-12 { return }
                    last = f
                }
            }
        }
    }

    /// The boundary is flat and finely jagged, like the owner's DSC_2908, without spikes: a detrended SD of 0.5–1.0 mm
    /// for the line itself (measured 0.72; the scene and penumbra roughen it as rendered) and a slope under 6
    /// everywhere (needles had about 37).
    @Test func fogBoundaryWandersWithoutSpikes() {
        let along = Array(stride(from: 0.0, to: 27.0, by: 0.03))
        var sds: [Double] = []
        for (variation, record) in Self.fogs {
            let offsets = along.map { LightLeak.boundaryDisplacement(along: $0, record: record, variation: variation) }
            sds.append(Self.detrendedSD(along, offsets))
            let steepest = zip(offsets, offsets.dropFirst()).map { abs($1 - $0) / 0.03 }.max() ?? 0
            #expect(steepest < 6, "variation \(variation): slope \(steepest)")
        }
        let median = sds.sorted()[sds.count / 2]
        #expect((0.5...1.0).contains(median), "median boundary SD \(median) mm")
    }

    /// Standard deviation of `y` about its least-squares line over `x`.
    static func detrendedSD(_ x: [Double], _ y: [Double]) -> Double {
        let n = Double(x.count)
        let mx: Double = x.reduce(0, +) / n
        let my: Double = y.reduce(0, +) / n
        var sxy = 0.0
        var sxx = 0.0
        for (a, b) in zip(x, y) {
            sxy += (a - mx) * (b - my)
            sxx += (a - mx) * (a - mx)
        }
        let slope = sxy / sxx
        var sum = 0.0
        for (a, b) in zip(x, y) {
            let r = b - my - slope * (a - mx)
            sum += r * r
        }
        return (sum / n).squareRoot()
    }

    /// The cause's field over a 4:3 frame (mm) at the peak of amount 0.6: a 0.5 mm grid, plus fine rows within 1 mm of
    /// the long edges, where the piping lines are.
    static func fieldGrid(_ variation: Int) -> [Double] {
        let records = LightLeak.records(variation: variation, aspect: 0.75)
        let peak = LightLeak.peakExposure(amount: 0.6)
        let fine = Array(stride(from: 0.01, to: 1.0, by: 0.02))
        let rows = Array(stride(from: 0.25, to: 27.0, by: 0.5)) + fine + fine.map { 27 - $0 }
        return rows.flatMap { y in
            stride(from: 0.25, to: 36.0, by: 0.5).map { x in
                simd_reduce_add(LightLeak.field(at: SIMD2(x, y), records: records, variation: variation, peak: peak))
            }
        }
    }

    /// Two variations of the same cause are different leaks, not one stamp: their fields differ by more than 2% of
    /// the brighter one's mean, for every pair among the first eight variations of each cause.
    @Test(arguments: LightLeak.causes.map(\.name))
    func variationsOfACauseDiffer(_ cause: String) {
        let variations = (0..<20000).filter { LightLeak.records(variation: $0, aspect: 0.75).first?.cause == cause }.prefix(8)
        let fields = variations.map(Self.fieldGrid)
        for i in fields.indices {
            for j in fields.indices where j > i {
                let difference = zip(fields[i], fields[j]).map { abs($0 - $1) }.reduce(0, +)
                let scale = max(fields[i].reduce(0, +), fields[j].reduce(0, +))
                #expect(difference > 0.02 * scale, "\(cause): variations differ by \(difference / scale) of the field")
            }
        }
    }

    /// The same variation always draws the same leak.
    @Test(arguments: [0, 1, 7, 12345, 9_999_999])
    func aVariationIsDeterministic(_ variation: Int) {
        #expect(LightLeak.records(variation: variation, aspect: 0.75) == LightLeak.records(variation: variation, aspect: 0.75))
        #expect(Self.fieldGrid(variation) == Self.fieldGrid(variation))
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

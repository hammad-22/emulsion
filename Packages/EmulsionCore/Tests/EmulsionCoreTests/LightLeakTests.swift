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

    /// The regression and full-size cases' leaks are what their names say, so a table change can't relabel them.
    @Test func theRegressionLeaksAreABandAndAFog() {
        let band = LightLeak.records(variation: RegressionCase.tungsten800Bands.lightLeakVariation, aspect: 0.75).first
        let fog = LightLeak.records(variation: RegressionCase.tungsten800Fog.lightLeakVariation, aspect: 0.75).first
        #expect(band?.cause == "loading band" && fog?.cause == "loading fog")
        #expect((fog?.depth ?? 0) > 9, "the fog is deep")
    }

    /// The roll ends where loading causes occur (the same for both).
    static var rollEnds: Double { LightLeak.causes.compactMap(\.rollEnds).max() ?? 0 }

    /// The variation reaches the kernel as a float: the last two (exact below 2^24) are different leaks.
    @Test func theLastVariationsReachTheKernelApart() throws {
        let last = LightLeak.variationCount - 1
        #expect(
            try Self.leakLight(width: 160, height: 120, amount: 0.8, variation: last - 1)
                != Self.leakLight(width: 160, height: 120, amount: 0.8, variation: last))
    }

    @Test(arguments: [(160, 120), (120, 160)], [0, 1, 2, 3, 4, 5, 6, 7, 16_777_214, 16_777_215])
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
            return roll > Self.rollEnds && roll < 1 - Self.rollEnds
        }.compactMap { LightLeak.records(variation: $0, aspect: 0.75).first?.cause }
        let rollEndCauses = Set(LightLeak.causes.filter { $0.rollEnds != nil }.map(\.name))
        #expect(!middle.contains { rollEndCauses.contains($0) })
        for cause in anywhere {
            let share = Double(middle.filter { $0 == cause.name }.count) / Double(middle.count)
            #expect(abs(share - cause.weight / total) < 0.03, "\(cause.name): \(share) vs \(cause.weight / total)")
        }
        #expect(primaries.contains("loading band") && primaries.contains("loading fog"))
        let ends = (0..<6000).filter { v in
            let roll = LightLeak.hash(0, lane: LightLeak.parameterLane, variation: v)
            return roll < Self.rollEnds || roll > 1 - Self.rollEnds
        }.compactMap { LightLeak.records(variation: $0, aspect: 0.75).first?.cause }
        let endTotal = LightLeak.causes.map(\.weight).reduce(0, +)
        for cause in LightLeak.causes {
            let share = Double(ends.filter { $0 == cause.name }.count) / Double(ends.count)
            #expect(abs(share - cause.weight / endTotal) < 0.04, "\(cause.name) at the roll ends: \(share)")
        }
        let fogShare = Double(primaries.filter { $0 == "loading fog" }.count) / Double(primaries.count)
        #expect(fogShare < 0.03, "fog is one of the rarer draws: \(fogShare)")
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
        #expect(worst < 2e-3, "worst relative difference \(worst)")
    }

    /// Faint back-side light exposes the red layer only, so the print is deep red where a leak fades; strong cores
    /// reach yellow-cream (Tungsten 800 at amount 1 over a dark scene, a fog over 16 mm deep, near the top of the fog
    /// ceilings; owner's leaks: faint hue 26–39°, fog core L* 87–90, C* 24–32, h 84–88°).
    @Test func faintLeaksAreRedAndStrongCoresCream() throws {
        let variation = try #require((0..<20000).first(where: Self.isDeepWholeFog))
        let fog = LightLeak.records(variation: variation, aspect: 0.75)[0]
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
        #expect(hue(faint) < 42 && faint.y > 25, "faint \(faint)")
        #expect(core.x > 85 && hypot(core.y, core.z) < 45 && hue(core) > 70, "core \(core)")
    }

    static func isDeepWholeFog(_ variation: Int) -> Bool {
        guard let r = LightLeak.records(variation: variation, aspect: 0.75).first else { return false }
        return r.cause == "loading fog" && r.source > 16 && !isCorner(r)
    }

    /// A corner fog's front runs across the corner, far off square (an end fog is tilted at most 6°).
    static func isCorner(_ r: LightLeak.Record) -> Bool { abs(r.normal.y) > 0.2 }

    /// A corner fog is the same front from the frame's end, not a round patch. Corner fogs are found by their light,
    /// not their record: a fog lit along less than 90% of its entering end. For each, along every row the lit depth
    /// from the end (to half the fog's peak):
    /// - is lit in one run that touches a long edge (the corner);
    /// - is deepest at that corner (within 80% of the deepest row) and tapers, so halfway along the lit run it is at most
    ///   75% of the corner's depth (a window of the full front, which read as a round patch, keeps its full depth);
    /// - lies on a straight, finely ragged line across the corner (within 1.2 mm RMS).
    /// Checked for every corner fog among the first 20,000 draws.
    @Test func cornerFogIsAFrontNotADisc() {
        var corners = 0
        for variation in 0..<20000 {
            guard let fog = LightLeak.records(variation: variation, aspect: 0.75).first, fog.cause == "loading fog" else { continue }
            let field = { (p: SIMD2<Double>) in LightLeak.field(at: p, records: [fog], variation: variation, peak: 1).x }
            let fromLeft = fog.normal.x < 0
            let rows = Array(stride(from: 0.25, to: 27.0, by: 0.5))
            let steps = Array(stride(from: 0.05, through: 36.0, by: 0.05))
            let peak = rows.map { field(SIMD2(fromLeft ? 0.05 : 35.95, $0)) }.max() ?? 0
            let depths = rows.map { y in
                steps.first { field(SIMD2(fromLeft ? $0 : 36 - $0, y)) < peak / 2 } ?? 36
            }
            let lit = depths.indices.filter { depths[$0] > 0.3 }
            guard let first = lit.first, let last = lit.last, lit.count < rows.count * 9 / 10 else { continue }
            corners += 1
            #expect(last - first + 1 == lit.count, "variation \(variation): lit along the end in more than one run")
            #expect(first == 0 || last == rows.count - 1, "variation \(variation): lit run does not reach a corner")
            let corner = first == 0 ? first : last
            let middle = (first + last) / 2
            let deepest = depths.max() ?? 0
            #expect(depths[corner] >= 0.8 * deepest, "variation \(variation): deepest away from the corner")
            #expect(
                depths[middle] <= 0.75 * depths[corner],
                "variation \(variation): no taper, \(depths[middle]) mm halfway against \(depths[corner]) mm at the corner")
            let ys = lit.map { rows[$0] }
            let xs = lit.map { depths[$0] }
            #expect(Self.detrendedSD(ys, xs) < 1.2, "variation \(variation): front off a straight line by \(Self.detrendedSD(ys, xs)) mm")
        }
        #expect(corners > 30, "\(corners) corner fogs")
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

    /// The boundary is flat and finely jagged, like the start-of-roll fog measured on the owner's film, without spikes or saw-tooth wedges: a
    /// detrended SD of 0.3–0.8 mm for the line itself (measured 0.42; shallow fogs are flatter; the scene and penumbra
    /// roughen it as rendered) and a slope under 3.5 everywhere (measured 2.7; needles had about 37).
    @Test func fogBoundaryWandersWithoutSpikes() {
        let along = Array(stride(from: 0.0, to: 27.0, by: 0.03))
        var sds: [Double] = []
        for (variation, record) in Self.fogs {
            let offsets = along.map { LightLeak.boundaryDisplacement(along: $0, record: record, variation: variation) }
            sds.append(Self.detrendedSD(along, offsets))
            let steepest = zip(offsets, offsets.dropFirst()).map { abs($1 - $0) / 0.03 }.max() ?? 0
            #expect(steepest < 3.5, "variation \(variation): slope \(steepest)")
        }
        let median = sds.sorted()[sds.count / 2]
        #expect((0.3...0.8).contains(median), "median boundary SD \(median) mm")
    }

    /// Fogs differ in kind: shallow ones a few mm in, deep ones, corner-only ones over part of the frame's height; most
    /// stay see-through (a ceiling of at most 3.5 stops) and only the deepest reach cream (5.5 stops and up).
    @Test func fogsDifferInKind() {
        let fogs = (0..<20000).compactMap { v in
            LightLeak.records(variation: v, aspect: 0.75).first.flatMap { $0.cause == "loading fog" ? $0 : nil }
        }.prefix(40)
        let depths = fogs.map(\.source)
        let ceilings = fogs.map { log2($0.ceilingExposure / 0.18) }
        #expect(depths.contains { $0 < 5 } && depths.contains { $0 > 14 }, "depths \(depths.sorted())")
        #expect(fogs.contains(where: Self.isCorner), "a corner-only fog")
        #expect(ceilings.filter { $0 <= 3.5 }.count > fogs.count / 2, "most see-through: \(ceilings.sorted())")
        for fog in fogs where log2(fog.ceilingExposure / 0.18) >= 5.5 && !Self.isCorner(fog) {
            #expect(fog.source > 13, "only deep fogs reach cream")
        }
    }

    /// How many causes a draw combines: one 65%, two 24.5%, three 10.5% (`extraCauseChance` 0.35, `thirdCauseChance`
    /// 0.3; not counting the piping rim, a second loading band or the opposite edge), each a different cause.
    @Test func causesCombineAtTheirRates() {
        let counts = (0..<20000).map { v in
            let records = LightLeak.records(variation: v, aspect: 0.75)
            let rim = records.count > 1 && records.last?.cause == "base piping" && records[0].cause != "base piping"
            let causes = (rim ? records.dropLast() : records[...]).map(\.cause)
            for cause in Set(causes) where causes.filter({ $0 == cause }).count > 1 {
                #expect(["loading band", "back not closed"].contains(cause), "variation \(v): \(causes)")
            }
            return Set(causes).count
        }
        for (n, rate) in [(1, 0.65), (2, 0.245), (3, 0.105)] {
            let share = Double(counts.filter { $0 == n }.count) / Double(counts.count)
            #expect(abs(share - rate) < 0.015, "\(n) causes: \(share) vs \(rate)")
        }
        #expect(!counts.contains { $0 > 3 })
    }

    /// Back not closed sometimes lets light in by both long edges at once, each record with its own draws.
    @Test func backNotClosedCanEnterByBothEdges() {
        let backs = (0..<20000).map { LightLeak.records(variation: $0, aspect: 0.75).filter { $0.cause == "back not closed" } }
        let both = backs.filter { $0.count == 2 }
        #expect(both.count > 50)
        for pair in both {
            #expect(simd_dot(pair[0].normal, pair[1].normal) < -0.9, "opposite edges")
            #expect(pair[0].source != pair[1].source && pair[0].strength != pair[1].strength)
        }
        #expect(backs.contains { $0.count == 1 && $0[0].normal.y > 0 } && backs.contains { $0.count == 1 && $0[0].normal.y < 0 })
    }

    /// Combined causes stay see-through together: where records overlap, the sum's exposure stays under the side's
    /// highest ceiling, at full strength.
    @Test func combinedCausesStayUnderTheirCeiling() {
        let peak = LightLeak.peakExposure(amount: 1)
        var checked = 0
        for v in 0..<3000 {
            let records = LightLeak.records(variation: v, aspect: 0.75)
            let ceilings = records.filter { $0.side == .back }.map(\.ceilingExposure)
            guard ceilings.count > 1, let top = ceilings.max(), top > 0 else { continue }
            checked += 1
            for y in stride(from: 0.5, to: 27.0, by: 1.0) {
                for x in stride(from: 0.5, to: 36.0, by: 1.0) {
                    let f = LightLeak.field(at: SIMD2(x, y), records: records, variation: v, peak: peak).x
                    #expect(peak * f <= top * (1 + 1e-9), "variation \(v) at (\(x), \(y))")
                }
            }
        }
        #expect(checked > 100)
    }

    /// The share of a 4:3 frame (0.5 mm grid) where the leak at `amount` exposes more than +1 stop over mid-gray, where
    /// the back-side light starts to turn from red to orange (`LightLeak.shareOnsetStops`).
    static func orangeArea(_ variation: Int, amount: Double) -> Double {
        let records = LightLeak.records(variation: variation, aspect: 0.75)
        let peak = LightLeak.peakExposure(amount: amount)
        var lit = 0
        var total = 0
        for y in stride(from: 0.25, to: 27.0, by: 0.5) {
            for x in stride(from: 0.25, to: 36.0, by: 0.5) {
                total += 1
                let f = LightLeak.field(at: SIMD2(x, y), records: records, variation: variation, peak: peak)
                if peak * simd_reduce_add(f) >= LightLeak.midGrayExposure * pow(2, LightLeak.shareOnsetStops.lowerBound) { lit += 1 }
            }
        }
        return Double(lit) / Double(total)
    }

    /// Separate accidents rarely all hit hard: a draw of two or three causes leaves most of the picture, under 30% of
    /// the frame orange at amount 0.6 (measured worst 12% for two and 16% for three over 5000
    /// draws; before the extra causes were weakened, 41% and 51%). One deep fog alone reaches about 43%, like the owner's fog (14.4 mm of 36).
    @Test func combinedCausesLeaveMostOfThePicture() {
        for v in 0..<2500 {
            let records = LightLeak.records(variation: v, aspect: 0.75)
            let causes = Set(records.map(\.cause)).subtracting(["base piping"])
            guard causes.count > 1 else { continue }
            let area = Self.orangeArea(v, amount: 0.6)
            #expect(area < 0.3, "variation \(v) (\(causes.sorted())): \(area) of the frame orange")
        }
    }

    /// An extra cause stays a red glow at full strength: its exposure is held under 1.5 stops, where the back-side light
    /// is still red (green under a tenth of red), so a wound-roll frame like variation 16 reads as a wound roll with a
    /// faint red glow, not a yellow edge.
    @Test func extraCausesStayRedAtFullStrength() {
        let peak = LightLeak.peakExposure(amount: 1)
        for v in Array(0..<1500) + [16] {
            let records = LightLeak.records(variation: v, aspect: 0.75)
            let main = records[0].cause
            for r in records.dropFirst() where r.cause != main && r.cause != "base piping" && r.side == .back {
                #expect(r.ceilingExposure > 0 && r.ceilingExposure <= LightLeak.extraCauseCeilingExposure * (1 + 1e-12))
                let brightest =
                    stride(from: 0.25, to: 27.0, by: 0.5).flatMap { y in
                        stride(from: 0.25, to: 36.0, by: 0.5).map { x in
                            peak * LightLeak.recordField(at: SIMD2(x, y), record: r, variation: v, peak: peak)
                        }
                    }.max() ?? 0
                let layers = LightLeak.layerExposure(SIMD3(brightest / peak, 0, 0), amount: 1)
                #expect(layers.y < 0.1 * layers.x, "variation \(v) \(r.cause): green \(layers.y / layers.x) of red")
            }
        }
    }

    /// Two loading bands never overlap along the film (before their tilts), so together they stay under their
    /// see-through ceiling.
    @Test func loadingBandsLieSideBySide() {
        let pairs = (0..<20000).map { LightLeak.records(variation: $0, aspect: 0.75).filter { $0.cause == "loading band" } }
            .filter { $0.count == 2 }
        #expect(pairs.count > 20)
        for pair in pairs {
            let centres = pair.map { $0.start + $0.width / 2 }
            #expect(abs(centres[0] - centres[1]) >= (pair[0].width + pair[1].width) / 2, "\(pair)")
        }
    }

    /// A pinhole is a round spot, not a rectangle: its field is the same all round its centre.
    @Test func pinholesAreRound() throws {
        let variation = try Self.variation(of: "front pinhole")
        let spot = try #require(LightLeak.records(variation: variation, aspect: 0.75).first)
        let centre = SIMD2(spot.offset + spot.width / 2, spot.alongCentre)
        for radius in [0.2, 0.5, 0.8, 1.1].map({ $0 * spot.width / 2 }) {
            let ring = stride(from: 0.0, to: 2 * Double.pi, by: Double.pi / 8).map { angle in
                LightLeak.field(at: centre + radius * SIMD2(cos(angle), sin(angle)), records: [spot], variation: variation, peak: 1).y
            }
            #expect((ring.max() ?? 0) - (ring.min() ?? 0) < 1e-9, "radius \(radius): \(ring)")
        }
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

    /// A preview's rounded size has a slightly different aspect from its export, so which records a variation draws
    /// must not depend on the aspect (W5): for sizes that occur in practice, the causes drawn are the same.
    @Test func previewAndExportDrawTheSameCauses() {
        let sizes: [[(Double, Double)]] = [
            [(4032, 3024), (2048, 1536), (1600, 1200), (512, 384)], [(6000, 4000), (2048, 1365), (512, 341)],
        ]
        var flipped = 0
        for group in sizes {
            let aspects = group.map { $0.1 / $0.0 }
            for v in 0..<20000 {
                let causes = aspects.map { LightLeak.records(variation: v, aspect: $0).map(\.cause) }
                if Set(causes.map { $0.joined(separator: "+") }).count > 1 { flipped += 1 }
            }
        }
        #expect(flipped == 0, "\(flipped) variations draw different causes at different sizes")
    }

    /// Pins every drawn leak: the records of variations 0..<5000 at 4:3 and 3:2, every field rounded to float, hashed
    /// (FNV-1a, 64-bit). The owner approved these leaks; a refactor must keep the hash, and an intended change must
    /// update it and say which variations moved.
    @Test func drawnLeaksArePinned() {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ text: String) {
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash &*= 0x100_0000_01b3
            }
        }
        for aspect in [0.75, 2.0 / 3.0] {
            for v in 0..<5000 {
                for r in LightLeak.records(variation: v, aspect: aspect) {
                    mix(r.cause)
                    for value in r.rows.flatMap({ [$0.x, $0.y, $0.z, $0.w] }) + [r.depth, r.start] { mix("\(Float(value)),") }
                }
                mix(";")
            }
        }
        #expect(hash == Self.pinnedLeaks, "drawn leaks hash \(String(hash, radix: 16))")
    }
    static let pinnedLeaks: UInt64 = 0x4c44_fac1_cabf_9b9a

    /// A finished picture with a leak stays a picture: finite, inside the display range, and the leak only adds light, except
    /// that picture white brighter than film's own white settles to it where the leak takes over, as on scene light.
    @Test func displayReferredPhotosTakeALeakSensibly() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let negative = try renderer.materialize(try renderer.developer.sceneFromDisplay(DisplayFixtures.proofChart()))
        var leaked = Adjustments.neutral
        (leaked.lightLeak, leaked.lightLeakVariation) = (1, try Self.variation(of: "loading fog"))
        let before = EmulsionTestCase.codes(try renderer.render(negative, .neutral))
        let after = EmulsionTestCase.codes(try renderer.render(negative, leaked))
        #expect(after.allSatisfy { $0.min() >= -0.5 && $0.max() <= 255.5 && $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        #expect(zip(before, after).map { $1.x - $0.x }.max() ?? 0 > 20, "the leak shows")
        let filmWhite = Fixtures.encode(FilmLook.stock.neutralPrint(FilmLook.displayWhiteScene)) * 255
        #expect(zip(before, after).allSatisfy { $1.x > min($0.x, filmWhite) - 1 }, "a leak only adds light")
    }

    /// A display-referred photo that is the neutral print of `scene`, as a JPEG of it would be (without 8-bit rounding).
    private static func photo(ofNeutralPrint scene: Negative) throws -> Negative {
        let renderer = EmulsionTestCase.sharedRenderer
        let print = try renderer.materialize(Negative(image: try renderer.render(scene, .neutral), contract: .sceneReferred)).image
        return try renderer.materialize(try renderer.developer.sceneFromDisplay(print))
    }

    /// A photo that is the print of a scene takes a leak as the scene does: mean gap inside the leak, codes (largest
    /// channel). Variation 156 (a deep fog) was 23.5 codes off when the photo's offset from its print stayed on the leak's
    /// light (MOV-191). With halation off and at the default amount.
    @Test(arguments: [156, 74, 19], [0, Adjustments().halation])
    func aPhotoOfASceneTakesALeakLikeTheScene(variation: Int, halation: Double) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let scene = Negative(image: SceneFixtures.patches(cell: 64), contract: .sceneReferred)
        let photo = try Self.photo(ofNeutralPrint: scene)
        var base = Adjustments.neutral
        base.halation = halation
        var leaked = base
        (leaked.lightLeak, leaked.lightLeakVariation) = (1, variation)
        let plain = EmulsionTestCase.codes(try renderer.render(scene, base))
        let film = EmulsionTestCase.codes(try renderer.render(scene, leaked))
        let codes = EmulsionTestCase.codes(try renderer.render(photo, leaked))
        let gaps = codes.indices.filter { (film[$0] - plain[$0]).max() > 20 }.map { simd_reduce_max(simd_abs(codes[$0] - film[$0])) }
        let mean = EmulsionTestCase.mean(gaps)
        print(String(format: "LEAK photo vs scene: variation %d, halation %.2f: mean gap %.2f codes", variation, halation, mean))
        #expect(gaps.count > 1000, "the leak covers part of the frame")
        #expect(mean < Self.leakGapCodes, "mean gap \(mean) codes")
    }

    private static let leakGapCodes = 5.0

    /// The leak's core on a real photo (CC0) has the colour it has on the scene the photo was printed from, on Tungsten 800:
    /// L* within 5 and hue within 5°, for a band, a deep fog and an edge glow. Core: the 5% of pixels the leak changes most.
    @Test(arguments: [74, 156, 19], [0.6, 1])
    func aLeaksCoreHasTheSameColourOnAPhotoAsOnItsScene(variation: Int, amount: Double) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let scene = Negative(image: try RealScene.iphone12ProRAW.image(), contract: .sceneReferred)
        let photo = try Self.photo(ofNeutralPrint: scene)
        var look = CuratedLooks.tungsten800
        look.grain = 0
        var leaked = look
        (leaked.lightLeak, leaked.lightLeakVariation) = (amount, variation)
        func lab(_ negative: Negative, _ a: Adjustments) throws -> [SIMD3<Double>] {
            EmulsionTestCase.codes(try renderer.render(negative, a)).map { ColorDifference.lab(fromDisplayP3: $0 / 255) }
        }
        let (plain, film, picture) = (try lab(scene, look), try lab(scene, leaked), try lab(photo, leaked))
        let core = film.indices.sorted { simd_distance(film[$0], plain[$0]) > simd_distance(film[$1], plain[$1]) }.prefix(film.count / 20)
        func median(_ colors: [SIMD3<Double>]) -> SIMD3<Double> {
            SIMD3((0..<3).map { c in core.map { colors[$0][c] }.sorted()[core.count / 2] })
        }
        let (onScene, onPhoto) = (median(film), median(picture))
        func hue(_ c: SIMD3<Double>) -> Double { atan2(c.z, c.y) * 180 / .pi }
        let hueGap = abs(remainder(hue(onPhoto) - hue(onScene), 360))
        print(
            String(
                format: "LEAK core %d at %.1f: L* %.1f / %.1f, hue %.1f / %.1f (scene / photo)", variation, amount, onScene.x, onPhoto.x,
                hue(onScene), hue(onPhoto)))
        #expect(abs(onPhoto.x - onScene.x) <= 5)
        #expect(hueGap <= 5)
    }

    /// The leaked relative print matches `renderRelative` under edits, with halation off and on.
    @Test(arguments: [0, 1.0], [(0.4, 0.2, 0.2, 0), (0.4, -0.4, 0.8, 0), (2, -0.6, 0.8, 0), (0.4, -0.4, 0.8, -1)])
    func theLeakedRelativePrintMatchesTheSwiftMirror(
        halation: Double, edit: (exposure: Double, color: Double, leak: Double, warmth: Double)
    ) throws {
        let photo = try Self.photo(
            ofNeutralPrint: Negative(image: SceneFixtures.patches(cell: 16), contract: .sceneReferred))
        try expectLeakedPrintMatchesTheSwiftMirror(photo, halation: halation, edit: edit)
    }

    /// The gamut fit's start moves from the photo's own to the print's as the leak takes over (MOV-132).
    @Test(arguments: [0.1, 0.4, 0.8])
    func aLeakOnVividPhotoColorsMatchesTheSwiftMirror(leak: Double) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let vivid = GamutFitTests.colors(fractions: [0.8, 0.9, 0.95, 0.999]).map { SIMD3<Float>($0) }
        let picture = Fixtures.image(width: 36, height: 24, space: SceneFixtures.linearP3) { x, y in vivid[y * 36 + x] }
        let photo = try renderer.materialize(try renderer.developer.sceneFromDisplay(picture))
        try expectLeakedPrintMatchesTheSwiftMirror(photo, halation: 0, edit: (0.4, 0.2, leak, 0))
    }

    private func expectLeakedPrintMatchesTheSwiftMirror(
        _ photo: Negative, halation: Double, edit: (exposure: Double, color: Double, leak: Double, warmth: Double)
    ) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        var a = Adjustments.neutral
        (a.halation, a.backing, a.exposure, a.color) = (halation, .unbacked, edit.exposure, edit.color)
        (a.lightLeak, a.lightLeakVariation, a.warmth) = (edit.leak, 156, edit.warmth)
        let model = a.model
        let exposed = try renderer.exposedScene(photo, a)
        let gpu = Fixtures.encodedFloats(try renderer.render(photo, a), space: SceneFixtures.linearP3)
        let unleaked = Fixtures.encodedFloats(photo.image, space: SceneFixtures.linearP3)
        let light = Fixtures.encodedFloats(exposed, space: SceneFixtures.linearP3)
        let glows = Fixtures.linear(try renderer.kernels.halationGlow(of: exposed, model: model, saturation: a.printSaturation))
        let k = Halation.layerReturn(amount: halation, backing: a.backing, greenShare: model.halationGreenShare)
        let gain = pow(2, a.exposure)
        var worst = 0.0
        for i in unleaked.indices {
            let glow = simd_max(glows[i], .zero) * gain
            let print = model.renderRelative(
                estimate: unleaked[i], edited: light[i] * gain, lights: a.printerLights, saturation: a.printSaturation,
                glow: glow, layerReturn: k, unleaked: unleaked[i] * gain)
            func exposed(_ light: SIMD3<Double>) -> (light: SIMD3<Double>, exposure: SIMD3<Double>) {
                model.exposeLayers(light * gain, saturation: a.printSaturation, glow: glow, layerReturn: k)
            }
            let share = model.photoShare(leaked: exposed(light[i]), unleaked: exposed(unleaked[i]))
            let reference = OutputGamut.fitPhotoP3(print, photo: model.display(fromSceneEstimate: unleaked[i]), share: share.min())
            let codes = SIMD3((0..<3).map { Fixtures.encode(gpu[i][$0]) - Fixtures.encode(reference[$0]) }) * 255
            worst = max(worst, simd_reduce_max(simd_abs(codes)))
        }
        print(
            String(
                format: "LEAK relative print vs mirror (%.1f, %.1f, %.1f): worst %.4f codes over %d pixels", edit.exposure, edit.color,
                edit.leak, worst, unleaked.count))
        #expect(worst <= 0.6)
    }

    /// Where a leak takes over a photo, Warmth prints it as on scene light, though retention treats the two apart.
    @Test(arguments: [-1.0, 1])
    func aStrongLeakTakesWarmthAsOnSceneLight(_ warmth: Double) {
        let model = FilmLook.stock
        let lights = RegressionCase.adjust { $0.warmth = warmth }.printerLights
        let photo = model.sceneEstimate(fromDisplay: SIMD3(repeating: 0.1))
        let leaked = photo + SIMD3(repeating: 0.18 * 8)
        let onPhoto = model.renderRelative(estimate: photo, edited: leaked, lights: lights, saturation: 1, unleaked: photo)
        let onScene = model.render(leaked, lights: lights)
        let gap = ColorDifference.deltaE2000(displayP3: ColorVolumeTests.encoded(onPhoto), ColorVolumeTests.encoded(onScene))
        #expect(gap < 0.2, "\(gap)")
    }

    /// The leak fades in from the photo itself: a barely visible one leaves the whole photo where it was.
    @Test func aVanishingLeakLeavesThePhotoAlone() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let photo = try renderer.materialize(try renderer.developer.sceneFromDisplay(DisplayFixtures.proofChart()))
        var leaked = Adjustments.neutral
        (leaked.lightLeak, leaked.lightLeakVariation) = (0.001, 156)
        let before = EmulsionTestCase.codes(try renderer.render(photo, .neutral))
        let after = EmulsionTestCase.codes(try renderer.render(photo, leaked))
        #expect(zip(before, after).map { simd_reduce_max(simd_abs($1 - $0)) }.max() ?? 255 < 0.5)
    }

    /// The photo's offset gives way to the leak as the film sees the light: with the Color control down or the exposure up,
    /// a red leak over a blue area prints the film's own colour, not the photo's blue. Largest channel gap, codes.
    @Test(arguments: [(exposure: 0.0, saturation: 0.2, leakStops: 4.0), (exposure: 3.0, saturation: 1.0, leakStops: 6.0)])
    func theLeakTakesOverUnderEdits(exposure: Double, saturation: Double, leakStops: Double) {
        let model = FilmLook.stock
        let blue = SIMD3(60.0, 110, 200) / 255
        let estimate = model.sceneEstimate(
            fromDisplay: SIMD3((0..<3).map { ColorMath.decode(blue[$0], curve: InputColorSpace.displayP3.curve) }))
        let red = 0.18 * pow(2, leakStops)
        let leak = model.inverseSensitivity * (red * LightLeak.shares[.back]!.strong)
        let gain = pow(2, exposure)
        let edited = (estimate + leak) * gain
        let film = model.render(edited, saturation: saturation)
        let photo = model.renderRelative(
            estimate: estimate, edited: edited, lights: .zero, saturation: saturation, unleaked: estimate * gain)
        let gap = SIMD3((0..<3).map { Fixtures.encode(min(1, photo[$0])) - Fixtures.encode(min(1, film[$0])) }) * 255
        #expect(simd_reduce_max(simd_abs(gap)) < 6, "\(gap)")
    }

    /// Light already past retention's white (a measured highlight) keeps its print until a leak reaches it, at every level.
    @Test(arguments: [5.0, 7.5, 9.1, 12])
    func aLeakThatAddsNothingKeepsEveryHighlight(stops: Double) {
        let light = SIMD3(1, 0.3, 0.2) * 0.18 * pow(2, stops)
        let model = FilmLook.stock
        func layers(_ light: SIMD3<Double>) -> (light: SIMD3<Double>, exposure: SIMD3<Double>) {
            model.exposeLayers(light, saturation: 1, glow: .zero, layerReturn: .zero)
        }
        #expect(model.photoShare(leaked: layers(light), unleaked: layers(light)) == .one)
        let nudged = model.photoShare(leaked: layers(light * 1.0001), unleaked: layers(light))
        #expect(nudged.min() > 0.999)
    }

    /// Codes of a photo colour under a back leak `stops` over mid-gray: the photo's print and the film's own.
    private static func underLeak(
        _ code: SIMD3<Double>, stops: Double, saturation: Double = 1, glow: SIMD3<Double> = .zero, layerReturn: SIMD3<Double> = .zero
    ) -> (photo: SIMD3<Double>, film: SIMD3<Double>) {
        let model = FilmLook.stock
        let estimate = model.sceneEstimate(
            fromDisplay: SIMD3((0..<3).map { ColorMath.decode(code[$0] / 255, curve: InputColorSpace.displayP3.curve) }))
        let leak = model.inverseSensitivity * (0.18 * pow(2, stops) * LightLeak.shares[.back]!.faint)
        let film = model.render(estimate + leak, saturation: saturation, glow: glow, layerReturn: layerReturn)
        let photo = model.renderRelative(
            estimate: estimate, edited: estimate + leak, lights: .zero, saturation: saturation, glow: glow,
            layerReturn: layerReturn, unleaked: estimate)
        func codes(_ c: SIMD3<Double>) -> SIMD3<Double> { SIMD3((0..<3).map { Fixtures.encode(min(1, max(0, c[$0]))) }) * 255 }
        return (codes(photo), codes(film))
    }

    private static let photoColours: [SIMD3<Double>] = {
        let levels = [0.0, 5, 26, 64, 128, 200, 230, 255]
        return levels.flatMap { r in levels.flatMap { g in levels.map { b in SIMD3(r, g, b) } } }
    }()

    /// As a leak rises, no photo colour jumps: a layer that saturation or the sensitivity crosstalk leaves unexposed
    /// used to lose its offset at once (57 codes, a contour across vivid areas). The print alone steps by up to 18.
    @Test(arguments: [1, 1.15])
    func aRisingLeakDrawsNoContour(saturation: Double) {
        var worst = 0.0
        for colour in Self.photoColours {
            var last = Self.underLeak(colour, stops: -12, saturation: saturation)
            for stops in stride(from: -11.95, to: 6, by: 0.05) {
                let next = Self.underLeak(colour, stops: stops, saturation: saturation)
                let step = simd_reduce_max(simd_abs(next.photo - last.photo)) - simd_reduce_max(simd_abs(next.film - last.film))
                worst = max(worst, step)
                last = next
            }
        }
        #expect(worst < 20, "\(worst) codes")
    }

    /// A leak too faint to show on the film (6 stops under mid-gray) doesn't show on the photo (37 codes with the layers' bare
    /// exposure ratio).
    @Test func aFaintLeakStaysFaintOnVividColours() {
        for colour in Self.photoColours {
            let (before, after) = (Self.underLeak(colour, stops: -30), Self.underLeak(colour, stops: -6))
            let change = simd_reduce_max(simd_abs(after.photo - before.photo)) - simd_reduce_max(simd_abs(after.film - before.film))
            #expect(change < 5, "\(colour): \(change) codes")
        }
    }

    /// A faint leak over a lamp's halo in the dark adds little to it: the halo is the photo's own light.
    @Test func aFaintLeakLeavesAHaloAlone() {
        let k = Halation.layerReturn(amount: 1, backing: .unbacked, greenShare: FilmLook.stock.halationGreenShare)
        let glow = SIMD3(repeating: 0.18 * pow(2, 8.0))
        func red(_ stops: Double) -> Double { Self.underLeak(SIMD3(5, 5, 5), stops: stops, glow: glow, layerReturn: k).photo.x }
        #expect(red(-4) - red(-30) < 3, "\(red(-30)) to \(red(-4)) codes")
    }
}

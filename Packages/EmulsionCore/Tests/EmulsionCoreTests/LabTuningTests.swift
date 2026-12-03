import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The lab build's per-render tuning (MOV-179): at its defaults every render is the approved one, bit for bit.
struct LabTuningTests {
    private static let context = CIContext(options: Renderer.contextOptions)

    /// The default look and every curated film look, on a photo seed above 4096 (the hash's high part).
    private static let looks: [Adjustments] = {
        var looks = [Adjustments()] + CuratedLooks.recipes.map(\.adjustments).filter { $0.process == .film }
        for i in looks.indices { looks[i].seed = 4_000_123 }
        return looks
    }()

    /// The render's raw half-float working-space pixels; without `tuning`, through the call the apps make.
    private static func pixels(_ scene: CIImage, _ a: Adjustments, tuning: LabTuning? = nil) throws -> [UInt16] {
        let negative = Negative(image: scene, contract: .sceneReferred)
        let renderer = EmulsionTestCase.sharedRenderer
        let image = try tuning.map { try renderer.render(negative, a, tuning: $0) } ?? renderer.render(negative, a)
        let (width, height) = (Int(image.extent.width), Int(image.extent.height))
        var halves = [UInt16](repeating: 0, count: width * height * 4)
        context.render(
            image, toBitmap: &halves, rowBytes: width * 8, bounds: image.extent, format: .RGBAh, colorSpace: Renderer.workingSpace)
        return halves
    }

    private static let grainScene = SceneFixtures.gradientScene(width: 480, height: 320)

    /// Grain above the coarse knee (0.45), so moving the knee shows.
    private static func grainPixels(_ tuning: LabTuning) throws -> [UInt16] {
        var a = Adjustments()
        (a.grain, a.seed) = (0.6, 12)
        return try pixels(grainScene, a, tuning: tuning)
    }

    /// The approved tuning takes the approved path (`printGrain`, no lab kernel), so its renders equal the main app's call
    /// bit for bit. That `printGrain` itself is unchanged is `ApprovedGrainKernelTests`'s check.
    @Test(arguments: [(240, 160), (1600, 1067)])
    func approvedTuningTakesTheApprovedKernel(size: (width: Int, height: Int)) throws {
        let scene = SceneFixtures.gradientScene(width: size.width, height: size.height)
        for a in Self.looks {
            #expect(try Self.pixels(scene, a, tuning: .approved) == Self.pixels(scene, a), "\(a)")
        }
    }

    /// The lab kernel at the approved values is `printGrain` up to float rounding: fast math folds `printGrain`'s
    /// constants, not the lab kernel's arguments. Measured: worst relative 1.5e-5 (every shape constant an argument).
    @Test func theLabKernelAtTheApprovedValuesIsThePrintGrain() throws {
        let kernels = EmulsionTestCase.kernels
        let scene = SceneFixtures.gradientScene(width: 800, height: 533)
        let params = Kernels.printGrainParameters(scene.extent, amount: 1, seed: 4_000_123)
        let approved = Fixtures.linear(try kernels.run(kernels.printGrain, scene.extent, [scene, params]))
        let lab = Fixtures.linear(
            try kernels.run(kernels.printGrainLab, scene.extent, [scene, params] + Kernels.printGrainLabShape(PrintGrainTuning())))
        let errors = zip(approved, lab).map { simd_reduce_max(abs($0 - $1) / simd_max($0, SIMD3(repeating: 1e-3))) }
        let (worst, differing) = (errors.max() ?? 0, Double(errors.count { $0 > 0 }) / Double(errors.count))
        print(
            String(
                format: "LAB GRAIN lab kernel vs printGrain at the approved values: worst relative %.2g, pixels differing %.3f",
                worst, differing))
        #expect(worst < 5e-5)
    }

    @Test func theDefaultsAreTheApprovedTuning() {
        #expect(LabTuning() == .approved)
        #expect(LabTuning.approved.clamped() == .approved)
        #expect(LabTuning.approved.isApproved)
        var moved = LabTuning()
        moved.halation.greenShare = 0.2
        #expect(!moved.isApproved)
        #expect(LabTuning().halation.baseThicknessMillimetres == Halation.baseThicknessMillimetres)
        #expect(LabTuning().halation.frameWidthMillimetres == FilmLook.frameWidthMillimetres)
    }

    @Test func halationDefaultsAreTheEngineConstants() {
        let t = HalationTuning()
        #expect(t.forwardExponent == Halation.forwardExponent && t.supportRadiusMillimetres == Halation.supportRadiusMillimetres)
        #expect(t.softClipStops == Halation.softClipStops && t.extendedAreaStops == Halation.highlightEnergyExtendedStops)
        #expect(t.highlightStartShare == Halation.highlightEnergyStartShare)
        #expect(t.highlightFullShare == Halation.highlightEnergyFullShare)
        #expect(t.litSurroundLower...t.litSurroundUpper == Halation.litSurround)
        #expect(t.hardClipLower...t.hardClipUpper == Halation.hardClipRange)
        #expect(t.clamped() == t)
    }

    @Test func halationClampingHoldsRangesAndOrder() {
        var t = HalationTuning()
        (t.forwardExponent, t.supportRadiusMillimetres, t.softClipStops, t.extendedAreaStops) = (0, 3, -1, 20)
        (t.highlightStartShare, t.highlightFullShare) = (0.95, 0.6)
        (t.litSurroundLower, t.litSurroundUpper, t.hardClipLower, t.hardClipUpper) = (0.4, 0.2, 2, -1)
        let c = t.clamped()
        #expect(c.forwardExponent == 1 && c.supportRadiusMillimetres == 1 && c.softClipStops == 0 && c.extendedAreaStops == 10)
        #expect(c.highlightStartShare == 0.95 && c.highlightFullShare == 0.95)
        #expect(c.litSurroundLower == 0.4 && c.litSurroundUpper == 0.4)
        #expect(c.hardClipLower == 1 && c.hardClipUpper == 1)
        (t.forwardExponent, t.supportRadiusMillimetres, t.highlightStartShare, t.highlightFullShare) = (9, 0, 0.1, 2)
        let d = t.clamped()
        #expect(d.forwardExponent == 8 && d.supportRadiusMillimetres == 0.25)
        #expect(d.highlightStartShare == 0.5 && d.highlightFullShare == 1)
    }

    /// One grain argument moved off its approved value.
    enum GrainMove: CaseIterable, Sendable {
        case finerCells, coarserCells, noFineOctave, fullFineOctave, noCoarseOctave, moreCoarseOctave, narrowCoarseCells,
            wideCoarseCells, lowKnee, noKnee, noSpeckFloor, fullSpeckFloor, evenSpecks, unevenSpecks, weaker, stronger,
            earlyRise, lateRise, flatHighlights, fallingHighlights, darks, brights, moreColor, reseed

        func apply(to t: inout PrintGrainTuning) {
            switch self {
            case .finerCells: t.cellScale = 0.6
            case .coarserCells: t.cellScale = 2
            case .noFineOctave: t.fineOctaveWeight = 0
            case .fullFineOctave: t.fineOctaveWeight = 1
            case .noCoarseOctave: t.coarseWeight = 0
            case .moreCoarseOctave: t.coarseWeight = 1.4
            case .narrowCoarseCells: t.coarseScale = 1.3
            case .wideCoarseCells: t.coarseScale = 3.5
            case .lowKnee: t.coarseKnee = 0.1
            case .noKnee: t.coarseKnee = 1
            case .noSpeckFloor: t.speckBase = 0
            case .fullSpeckFloor: t.speckBase = 1
            case .evenSpecks: t.speckSpread = 0
            case .unevenSpecks: t.speckSpread = 1.7
            case .weaker: t.strength = 0.02
            case .stronger: t.strength = 0.12
            case .earlyRise: t.toneShadowRise = 0.08
            case .lateRise: t.toneShadowRise = 0.45
            case .flatHighlights: t.toneHighlightFall = 0
            case .fallingHighlights: t.toneHighlightFall = 1.05
            case .darks: t.toneBalance = -0.8
            case .brights: t.toneBalance = 0.8
            case .moreColor: t.colorHint = 0.4
            case .reseed: t.seedOffset = 1
            }
        }
    }

    @Test(arguments: GrainMove.allCases)
    func eachGrainArgumentChangesTheRender(move: GrainMove) throws {
        let approved = try Self.grainPixels(.approved)
        var tuning = LabTuning()
        move.apply(to: &tuning.grain)
        #expect(try Self.grainPixels(tuning) != approved)
        tuning.grain = PrintGrainTuning()
        #expect(try Self.grainPixels(tuning) == approved)
    }

    @Test func aSeedOffsetIsDeterministicAndWraps() throws {
        var tuning = LabTuning()
        tuning.grain.seedOffset = 77
        #expect(try Self.grainPixels(tuning) == Self.grainPixels(tuning))
        let last = Double(Adjustments.grainSeedCount - 1)
        tuning.grain.seedOffset = 1
        #expect(tuning.grain.seed(for: last) == 0)
        #expect(tuning.grain.seed(for: 12) == 13)
        #expect(PrintGrainTuning().seed(for: last) == last)
    }

    /// At the approved values the norms are the kernel's former literals, exactly.
    @Test func theNormsAreTheApprovedLiteralsAtTheApprovedValues() {
        #expect(PrintGrainTuning.coarseNorm(weight: 0.7) == 0.847)
        #expect(PrintGrainTuning.coarseNorm(weight: 0.7, fineWeight: 0.5) == 0.847)
        #expect(PrintGrainTuning.speckNorm(spread: 0.9) == 1.122)
        #expect(PrintGrainTuning.speckNorm(spread: 0.9, base: 0.55) == 1.122)
        let t = PrintGrainTuning()
        #expect(PrintGrainTuning.coarseNorm(weight: t.coarseWeight, fineWeight: t.fineOctaveWeight) == 0.847)
        #expect(PrintGrainTuning.speckNorm(spread: t.speckSpread, base: t.speckBase) == 1.122)
        #expect(PrintGrainTuning.speckNorm(spread: 0, base: 0).isFinite)
    }

    /// One grain argument moved to an end of its range, with the σ ratio to the approved grain it should give.
    enum SpreadMove: CaseIterable, Sendable {
        case noCoarseOctave, mostCoarseOctave, noFineOctave, fullFineOctave, noSpeckFloor, fullSpeckFloor, evenSpecks,
            mostUnevenSpecks, narrowCoarseCells, widestCoarseCells, noKnee, zeroKnee, doubleStrength, lateRise, flatHighlights,
            fullHighlightFall

        func apply(to t: inout PrintGrainTuning) {
            switch self {
            case .noCoarseOctave: t.coarseWeight = 0
            case .mostCoarseOctave: t.coarseWeight = 1.5
            case .noFineOctave: t.fineOctaveWeight = 0
            case .fullFineOctave: t.fineOctaveWeight = 1
            case .noSpeckFloor: t.speckBase = 0
            case .fullSpeckFloor: t.speckBase = 1
            case .evenSpecks: t.speckSpread = 0
            case .mostUnevenSpecks: t.speckSpread = 1.8
            case .narrowCoarseCells: t.coarseScale = 1.2
            case .widestCoarseCells: t.coarseScale = 4
            case .noKnee: t.coarseKnee = 1
            case .zeroKnee: t.coarseKnee = 0
            case .doubleStrength: t.strength = 0.09
            case .lateRise: t.toneShadowRise = 0.5
            case .flatHighlights: t.toneHighlightFall = 0
            case .fullHighlightFall: t.toneHighlightFall = 1.1
            }
        }

        /// The expected σ ratio and its tolerance at 1200 px (1 px cells), mid-gray, amount 0.35. Measured: coarse weight
        /// 0 / 1.5 0.909 / 1.107 and fine weight 0 / 1 0.960 / 1.065, as the octave norm assumes octaves of equal variance
        /// and 1 px cells sample the fine octave on its lattice; speck base and spread within 0.2%; coarse scale within
        /// 0.2% (not in the norm); knee 1 1.000 (the amount is below either knee) and 0 0.771 (the coarse octave gone,
        /// not renormalized); strength 0.09 1.9998; shadow rise 0.5 1.000 (mid-gray is past it); highlight fall 0 / 1.1
        /// 1.073 / 0.939, the envelope's (1.1 − fall·0.125) at mid-gray's lightness.
        var expected: (ratio: Double, tolerance: Double) {
            switch self {
            case .noCoarseOctave, .mostCoarseOctave: (1, 0.12)
            case .noFineOctave, .fullFineOctave: (1, 0.08)
            case .noSpeckFloor, .fullSpeckFloor, .evenSpecks, .mostUnevenSpecks, .narrowCoarseCells, .widestCoarseCells: (1, 0.01)
            case .noKnee, .lateRise: (1, 0.005)
            case .zeroKnee: (0.771, 0.02)
            case .doubleStrength: (2, 0.01)
            case .flatHighlights: (1.073, 0.01)
            case .fullHighlightFall: (0.939, 0.01)
            }
        }
    }

    /// How each shape argument moves the grain's per-pixel spread: the norms hold it roughly as the octave weights and
    /// speck gain change; the rest change it by design or not at all at mid-gray.
    @Test(arguments: SpreadMove.allCases)
    func theGrainSpreadFollowsTheShape(move: SpreadMove) throws {
        func spread(_ grain: PrintGrainTuning) throws -> Double {
            let scene = GrainMeasurement.flat(stops: 0, width: 1200, height: 900)
            var tuning = LabTuning()
            tuning.grain = grain
            var a = Adjustments.neutral
            (a.grain, a.seed) = (0.35, 5)
            let image = try EmulsionTestCase.sharedRenderer.render(Negative(image: scene, contract: .sceneReferred), a, tuning: tuning)
            return EmulsionTestCase.sd(GrainMeasurement.lumaCodes(GrainMeasurement.linearCrop(image, x: 400, y: 250, size: 400)))
        }
        var moved = PrintGrainTuning()
        move.apply(to: &moved)
        let ratio = try spread(moved) / spread(PrintGrainTuning())
        print(String(format: "LAB GRAIN σ ratio to approved, %@: %.4f", "\(move)", ratio))
        #expect(abs(ratio - move.expected.ratio) < move.expected.tolerance)
    }

    @Test func clampingHoldsTheRanges() {
        var t = LabTuning()
        (t.grain.cellScale, t.grain.coarseWeight, t.grain.toneBalance) = (9, -1, 4)
        (t.grain.speckSpread, t.grain.colorHint, t.grain.seedOffset) = (5, -1, -3)
        (t.halation.returnGainStops, t.halation.baseThicknessMillimetres) = (-5, 1)
        (t.halation.frameWidthMillimetres, t.halation.greenShare) = (100, 2)
        let c = t.clamped()
        #expect(c.grain.cellScale == 3 && c.grain.coarseWeight == 0 && c.grain.toneBalance == 1)
        #expect(c.grain.speckSpread == 1.8 && c.grain.colorHint == 0 && c.grain.seedOffset == 0)
        (t.grain.fineOctaveWeight, t.grain.coarseScale, t.grain.coarseKnee, t.grain.speckBase) = (2, 0, -1, 3)
        (t.grain.strength, t.grain.toneShadowRise, t.grain.toneHighlightFall) = (1, 0, 5)
        let g = t.clamped().grain
        #expect(g.fineOctaveWeight == 1 && g.coarseScale == 1.2 && g.coarseKnee == 0 && g.speckBase == 1)
        #expect(g.strength == 0.15 && g.toneShadowRise == 0.05 && g.toneHighlightFall == 1.1)
        (t.grain.fineOctaveWeight, t.grain.coarseScale, t.grain.strength, t.grain.toneShadowRise) = (-1, 9, -1, 1)
        let h = t.clamped().grain
        #expect(h.fineOctaveWeight == 0 && h.coarseScale == 4 && h.strength == 0 && h.toneShadowRise == 0.5)
        #expect(c.halation.returnGainStops == -2 && c.halation.baseThicknessMillimetres == 0.2)
        #expect(c.halation.frameWidthMillimetres == 56 && c.halation.greenShare == 0.5)
        t.grain.seedOffset = .max
        #expect(t.clamped().grain.seedOffset == Adjustments.grainSeedCount - 1)
        t.halation.greenShare = nil
        #expect(t.clamped().halation.greenShare == nil)
        #expect(LabTuning.approved.clamped().halation.greenShare == nil)
    }

    @Test func tuningRoundTrips() throws {
        var t = LabTuning()
        t.grain = PrintGrainTests.labTuning
        (t.halation.frameWidthMillimetres, t.halation.greenShare) = (24, 0.1)
        (t.halation.forwardExponent, t.halation.softClipStops, t.halation.highlightStartShare) = (5, 3, 0.7)
        (t.halation.litSurroundLower, t.halation.hardClipUpper) = (0.05, 0.99)
        #expect(try JSONDecoder().decode(LabTuning.self, from: JSONEncoder().encode(t)) == t)
        #expect(try JSONDecoder().decode(LabTuning.self, from: JSONEncoder().encode(LabTuning.approved)) == .approved)
    }

    @Test func theEffectiveTuningIsApprovedForTheDigicamProcessAndClampedOtherwise() {
        var tuned = LabTuning()
        tuned.grain.cellScale = 9
        #expect(tuned.effective(for: Adjustments()).grain.cellScale == PrintGrainTuning.cellScaleRange.upperBound)
        #expect(tuned.effective(for: .defaults(for: .digicam)) == .approved)
        #expect(LabTuning.approved.effective(for: Adjustments()) == .approved)
    }

    /// The clip shares set the clipped light, which no render reads from the tuning (HalationTuningTests
    /// .theClipSharesAreNotRendered), so moving only them keeps the approved render and its caches.
    @Test func theEffectiveTuningIgnoresTheClipShares() {
        var shares = LabTuning()
        (shares.halation.highlightStartShare, shares.halation.highlightFullShare) = (0.6, 0.7)
        #expect(!shares.isApproved)
        #expect(shares.effective(for: Adjustments()) == .approved)
        shares.grain.cellScale = 2
        let effective = shares.effective(for: Adjustments())
        #expect(effective.grain.cellScale == 2)
        #expect(effective.halation.highlightStartShare == Halation.highlightEnergyStartShare)
        #expect(effective.halation.highlightFullShare == Halation.highlightEnergyFullShare)
    }

    /// The tuning lives only in the lab build: edits and recipes keep their stored form.
    @Test func editsAndRecipesStoreNoLabTuning() throws {
        #expect(Mirror(reflecting: Adjustments()).children.count == 18)
        func keys(_ value: Any) -> [String] {
            if let object = value as? [String: Any] { return object.keys + object.values.flatMap(keys) }
            if let array = value as? [Any] { return array.flatMap(keys) }
            return []
        }
        for recipe in CuratedLooks.recipes {
            let stored = keys(try JSONSerialization.jsonObject(with: recipe.encoded()))
            #expect(!stored.isEmpty)
            #expect(!stored.contains { $0.lowercased().contains("tuning") || $0.lowercased().contains("lab") }, "\(stored)")
        }
        let edit = keys(try JSONSerialization.jsonObject(with: JSONEncoder().encode(Adjustments())))
        #expect(!edit.contains { $0.lowercased().contains("tuning") || $0.lowercased().contains("lab") }, "\(edit)")
    }

    @Test func lightLeakCausesComeFromTheCauseTable() {
        let names = Set(LightLeak.causes.map(\.name))
        for variation in 0..<12 {
            var a = Adjustments()
            a.lightLeakVariation = variation
            let drawn = a.lightLeakCauses(aspect: 2.0 / 3)
            #expect(!drawn.isEmpty && drawn.count <= LightLeak.maximumRecords)
            #expect(drawn.allSatisfy(names.contains), "\(drawn)")
            #expect(drawn == a.lightLeakCauses(aspect: 2.0 / 3))
            #expect(drawn == LightLeak.records(variation: variation, aspect: 2.0 / 3).map(\.cause))
        }
    }

}

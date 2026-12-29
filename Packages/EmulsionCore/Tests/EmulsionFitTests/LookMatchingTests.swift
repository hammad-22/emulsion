import EmulsionCore
import Foundation
import Testing
import simd

@testable import EmulsionFit

@Suite("Look-matching evaluation harness (MOV-209)")
struct LookMatchingTests {
    @Test("OKLab SWD is zero for identical distributions, invariant to permutation, and nil for empty or non-finite inputs")
    func swdIdentityAndPermutationInvariance() throws {
        let pixels: [SIMD3<Double>] = [
            SIMD3(0.05, 0.04, 0.03),
            SIMD3(0.18, 0.18, 0.18),
            SIMD3(0.55, 0.35, 0.22),
            SIMD3(0.12, 0.32, 0.09),
            SIMD3(0.20, 0.45, 0.80),
            SIMD3(0.90, 0.88, 0.85),
        ]
        let identical = try #require(LookMatchingMetrics.slicedWassersteinOKLab(linearP3: pixels, pixels))
        #expect(identical == 0)

        let permuted = [pixels[4], pixels[1], pixels[5], pixels[0], pixels[3], pixels[2]]
        let swdPermuted = try #require(LookMatchingMetrics.slicedWassersteinOKLab(linearP3: pixels, permuted))
        #expect(swdPermuted < 1e-15, "expected permutation invariance, got \(swdPermuted)")

        // Unequal sample counts (duplicating each pixel twice preserves the empirical distribution).
        let doubled = pixels + pixels
        let swdDoubled = try #require(LookMatchingMetrics.slicedWassersteinOKLab(linearP3: pixels, doubled))
        #expect(swdDoubled < 1e-15, "expected equal-distribution invariance across N != M, got \(swdDoubled)")

        // Empty or non-finite distributions must return nil (never 0 or hang).
        #expect(LookMatchingMetrics.slicedWassersteinOKLab(linearP3: [], pixels) == nil)
        #expect(LookMatchingMetrics.luminanceQuantileL1(linearP3: [], pixels) == nil)
        let withNaN = [SIMD3<Double>(.nan, 0.5, 0.5), SIMD3(0.2, 0.2, 0.2)]
        #expect(LookMatchingMetrics.slicedWassersteinOKLab(linearP3: pixels, withNaN) == nil)
        #expect(LookMatchingMetrics.luminanceQuantileL1(linearP3: pixels, withNaN) == nil)
    }

    @Test("Luminance-quantile L1 measures relative luminance Y (not OKLab lightness)")
    func luminanceQuantileMeasuresRelativeLuminance() throws {
        let black = [SIMD3<Double>(0, 0, 0)]
        let mid = [SIMD3<Double>(0.125, 0.125, 0.125)]
        let diff = try #require(LookMatchingMetrics.luminanceQuantileL1(linearP3: black, mid))
        #expect(abs(diff - 0.125) < 1e-6, "expected relative luminance diff 0.125, got \(diff)")
    }

    @Test("OKLab SWD, luminance-quantile L1, ΔE00 and ΔE_ITP increase monotonically with exposure and warmth shifts")
    func metricsGrowWithTheShift() {
        typealias Metrics = LookMatchingEvaluationReport.Metrics
        func expectGrowth(_ candidates: [LookMatchingRecipe], _ metrics: [String: (Metrics) -> Double?]) {
            let reports = candidates.map {
                LookMatchingBenchmark.evaluate(model: FilmLook.stock, groundTruth: LookMatchingRecipe(), candidate: $0).overall
            }
            for (name, metric) in metrics.sorted(by: { $0.key < $1.key }) {
                let values = reports.compactMap(metric)
                #expect(values.count == reports.count, "\(name) is missing")
                #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 }, "\(name): \(values)")
            }
        }
        expectGrowth(
            [0.0, 0.25, 0.5, 1.0].map { LookMatchingRecipe(exposureStops: $0) },
            [
                "SWD": \.oklabSWD, "luminance L1": \.luminanceQuantileL1, "ΔE00": { $0.meanDeltaE00 },
                "ΔE_ITP": { $0.meanDeltaEITP },
            ])
        expectGrowth(
            [0.0, 0.05, 0.12, 0.25].map { LookMatchingRecipe(printerLights: SIMD3($0, 0, -$0)) },
            ["SWD": \.oklabSWD, "ΔE00": { $0.meanDeltaE00 }, "ΔE_ITP": { $0.meanDeltaEITP }])
    }

    @Test("Synthetic recovery benchmark is exact for matching recipe, disjoint from fitting scenes, and deterministic")
    func syntheticRecoveryBenchmarkExactAndDeterministic() throws {
        let heldOutFlat = LookMatchingEvaluationReport.SceneCategory.allCases.flatMap(\.heldOutScenes)
        for trainColor in LookMatchingBenchmark.fittingScenes {
            #expect(!heldOutFlat.contains(trainColor))
        }

        let model = FilmLook.stock
        let recipe = LookMatchingRecipe(exposureStops: 0.35, printerLights: SIMD3(0.06, -0.02, -0.05), saturation: 1.08)

        let exact = LookMatchingBenchmark.evaluate(model: model, groundTruth: recipe, candidate: recipe)
        #expect(exact.categories.count == LookMatchingEvaluationReport.SceneCategory.allCases.count)
        #expect(exact.overall.oklabSWD == 0)
        #expect(exact.overall.luminanceQuantileL1 == 0)
        #expect(exact.overall.maxDeltaE00 == 0)
        #expect(exact.overall.maxDeltaEITP == 0)

        let perturbed = LookMatchingRecipe(exposureStops: 0.10, printerLights: SIMD3(-0.04, 0.02, 0.05), saturation: 0.92)
        let r1 = LookMatchingBenchmark.evaluate(model: model, groundTruth: recipe, candidate: perturbed)
        let r2 = LookMatchingBenchmark.evaluate(model: model, groundTruth: recipe, candidate: perturbed)
        #expect(r1 == r2)
        #expect(r1.markdownSummary() == r2.markdownSummary())
        #expect(try r1.reportJSON() == r2.reportJSON())
        #expect(r1.markdownSummary().contains("skin-tones"))
        #expect(r1.markdownSummary().contains("bright-neon"))
    }

    /// ITU-R BT.2124-0 Annex 4's worked example. The XYZ measurement [36, 15, 190] cd/m² reproduces the printed ITP to
    /// its 4 decimals. For the expected BT.2100 blue, [8.753, 2.291, 181.3] cd/m², T and P do too, but the printed I
    /// (0.3554) is 3e-4 below what Annex 1 gives: colour-science 0.4.7 (BSD-3) agrees with us at 0.35570, so it is
    /// checked against colour-science and loosely against the print.
    @Test("ΔE_ITP reproduces ITU-R BT.2124 Annex 4's worked example")
    func deltaEITPMatchesBT2124WorkedExample() {
        let measured = LookMatchingMetrics.itp(fromXYZ: SIMD3(36, 15, 190))
        #expect(simd_reduce_max(simd_abs(measured - SIMD3(0.3568, 0.1321, -0.1629))) <= 0.5e-4, "\(measured)")

        let bt2020 = InputColorSpace.hlgRec2020.primaries
        let xyzFromBT2020 = ColorMath.rgbToXYZ(bt2020.r, bt2020.g, bt2020.b, white: bt2020.white)
        let expected = LookMatchingMetrics.itp(fromXYZ: xyzFromBT2020 * SIMD3(8.753, 2.291, 181.3))
        let colourScience = SIMD3(0.35569814587136306, 0.1346493485779265, -0.1614228008162023)
        #expect(simd_reduce_max(simd_abs(expected - colourScience)) < 1e-6, "\(expected)")
        #expect(abs(expected.x - 0.3554) < 4e-4 && abs(expected.y - 0.1346) <= 0.5e-4 && abs(expected.z + 0.1613) <= 1.5e-4)

        // Step 5 on the printed ITP values gives the printed 2.363.
        let printed = LookMatchingMetrics.deltaEITP(itp: SIMD3(0.3554, 0.1346, -0.1613), SIMD3(0.3568, 0.1321, -0.1629))
        #expect(abs(printed - 2.363) < 0.5e-3, "\(printed)")
    }

    /// Linear Display P3 pairs at 100 cd/m² white against colour-science 0.4.7's `delta_E_ITP` (via BT.2020 RGB).
    @Test(
        "ΔE_ITP of linear Display P3 pairs matches colour-science",
        arguments: [
            (SIMD3<Double>(1, 0, 0), SIMD3<Double>(0, 0, 1), 361.8628438998291),
            (SIMD3(0.18, 0.18, 0.18), SIMD3(0.2, 0.18, 0.16), 8.420657136002749),
            (SIMD3(0.5, 0.5, 0.5), SIMD3(0.52, 0.52, 0.52), 2.6891402675149534),
            (SIMD3(0.42, 0.28, 0.16), SIMD3(0.24, 0.51, 0.72), 83.63710361344812),
            (SIMD3(0.9, 0.1, 0.05), SIMD3(0.85, 0.15, 0.08), 27.978526891939456),
            (SIMD3(0.01, 0.01, 0.01), SIMD3(0.012, 0.01, 0.009), 7.116314870260284),
        ])
    func deltaEITPMatchesColourScience(a: SIMD3<Double>, b: SIMD3<Double>, reference: Double) {
        let ours = LookMatchingMetrics.deltaEITP(linearP3: a, b)
        #expect(abs(ours - reference) < 1e-6 * reference, "\(ours) vs \(reference)")
        #expect(abs(ours - LookMatchingMetrics.deltaEITP(linearP3: b, a)) < 1e-12)
    }

    /// Ottosson (2020), "A perceptual color space for image processing": the post's table of XYZ (D65) → OKLab, 3 decimals.
    @Test(
        "OKLab reproduces Ottosson's published XYZ examples",
        arguments: [
            (SIMD3<Double>(0.950, 1.000, 1.089), SIMD3<Double>(1.000, 0.000, 0.000)),
            (SIMD3(1.000, 0.000, 0.000), SIMD3(0.450, 1.236, -0.019)),
            (SIMD3(0.000, 1.000, 0.000), SIMD3(0.922, -0.671, 0.263)),
            (SIMD3(0.000, 0.000, 1.000), SIMD3(0.153, -1.415, -0.449)),
        ])
    func oklabMatchesOttossonTable(xyz: SIMD3<Double>, published: SIMD3<Double>) {
        let lab = LookMatchingMetrics.oklab(fromXYZ: xyz)
        #expect(simd_reduce_max(simd_abs(lab - published)) <= 1e-3, "\(lab) vs \(published)")
        let roundTrip = OutputGamut.oklab(fromLinearP3: OutputGamut.linearP3(fromOKLab: lab))
        // The kernel's inverse matrices are published to 10 digits, so the round trip closes to about 4e-8.
        #expect(simd_reduce_max(simd_abs(roundTrip - lab)) < 1e-7)
    }

    /// SplitMix64 from seed 1234567: the reference sequence of Vigna's splitmix64.c (public domain), which the
    /// SWD slices depend on for run-to-run determinism.
    @Test("SplitMix64 reproduces its reference sequence")
    func splitMixMatchesReference() {
        var random = SplitMix64(seed: 1_234_567)
        let outputs = (0..<5).map { _ in random.next() }
        #expect(
            outputs == [
                6_457_827_717_110_365_317, 3_203_168_211_198_807_973, 9_817_491_932_198_370_423,
                4_593_380_528_125_082_431, 16_408_922_859_458_223_821,
            ])
    }

    /// One-dimensional W1 for unequal sample counts against SciPy 1.18.1's `wasserstein_distance` (BSD-3).
    @Test("1D Wasserstein distance matches SciPy for unequal sample counts")
    func wasserstein1DMatchesSciPy() {
        let a = LookMatchingMetrics.wasserstein1D(sortedA: [0.1, 0.4, 0.4, 0.9], sortedB: [0.2, 0.3, 1.5])
        #expect(abs(a - 0.31666666666666665) < 1e-12, "\(a)")
        let b = LookMatchingMetrics.wasserstein1D(sortedA: [-1.0, 0.0, 2.5], sortedB: [-2.0, 0.5, 0.5, 0.7, 3.0])
        #expect(abs(b - 0.92) < 1e-12, "\(b)")
    }
}

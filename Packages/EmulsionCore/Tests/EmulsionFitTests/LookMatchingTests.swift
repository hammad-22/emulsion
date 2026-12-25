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
    func metricsAreMonotonicUnderExposureAndWarmthShifts() {
        let model = FilmLook.stock
        let truth = LookMatchingRecipe(exposureStops: 0, printerLights: .zero, saturation: 1)

        var prevExposureSWD = -1.0
        var prevExposureLum = -1.0
        var prevExposureDE00 = -1.0
        var prevExposureITP = -1.0
        for stops in [0.0, 0.25, 0.5, 1.0] {
            let report = LookMatchingBenchmark.evaluate(
                model: model,
                groundTruth: truth,
                candidate: LookMatchingRecipe(exposureStops: stops)
            )
            #expect(report.overallOKLabSWD > prevExposureSWD)
            #expect(report.overallLuminanceQuantileL1 > prevExposureLum)
            #expect(report.overallMeanDeltaE00 > prevExposureDE00)
            #expect(report.overallMeanDeltaEITP > prevExposureITP)
            prevExposureSWD = report.overallOKLabSWD
            prevExposureLum = report.overallLuminanceQuantileL1
            prevExposureDE00 = report.overallMeanDeltaE00
            prevExposureITP = report.overallMeanDeltaEITP
        }

        var prevWarmthSWD = -1.0
        var prevWarmthDE00 = -1.0
        var prevWarmthITP = -1.0
        for warmth in [0.0, 0.05, 0.12, 0.25] {
            let report = LookMatchingBenchmark.evaluate(
                model: model,
                groundTruth: truth,
                candidate: LookMatchingRecipe(printerLights: SIMD3(warmth, 0, -warmth))
            )
            #expect(report.overallOKLabSWD > prevWarmthSWD)
            #expect(report.overallMeanDeltaE00 > prevWarmthDE00)
            #expect(report.overallMeanDeltaEITP > prevWarmthITP)
            prevWarmthSWD = report.overallOKLabSWD
            prevWarmthDE00 = report.overallMeanDeltaE00
            prevWarmthITP = report.overallMeanDeltaEITP
        }
    }

    @Test("Synthetic recovery benchmark is exact for matching recipe, disjoint from fitting scenes, and deterministic")
    func syntheticRecoveryBenchmarkExactAndDeterministic() throws {
        // Verify train and held-out scenes are strictly disjoint.
        let heldOutFlat = LookMatchingBenchmark.heldOutScenes.values.flatMap { $0 }
        for trainColor in LookMatchingBenchmark.fittingScenes {
            #expect(!heldOutFlat.contains(trainColor))
        }

        let model = FilmLook.stock
        let recipe = LookMatchingRecipe(exposureStops: 0.35, printerLights: SIMD3(0.06, -0.02, -0.05), saturation: 1.08)

        let exact = LookMatchingBenchmark.evaluate(model: model, groundTruth: recipe, candidate: recipe)
        #expect(exact.categories.count == LookMatchingEvaluationReport.SceneCategory.allCases.count)
        #expect(exact.overallOKLabSWD == 0)
        #expect(exact.overallLuminanceQuantileL1 == 0)
        #expect(exact.overallMaxDeltaE00 == 0)
        #expect(exact.overallMaxDeltaEITP == 0)

        let perturbed = LookMatchingRecipe(exposureStops: 0.10, printerLights: SIMD3(-0.04, 0.02, 0.05), saturation: 0.92)
        let r1 = LookMatchingBenchmark.evaluate(model: model, groundTruth: recipe, candidate: perturbed)
        let r2 = LookMatchingBenchmark.evaluate(model: model, groundTruth: recipe, candidate: perturbed)
        #expect(r1 == r2)
        #expect(r1.markdownSummary() == r2.markdownSummary())
        #expect(try r1.reportJSON() == r2.reportJSON())
        #expect(r1.markdownSummary().contains("skin-tones"))
        #expect(r1.markdownSummary().contains("bright-neon"))
    }

    /// Sharma, Wu & Dalal (2005), Color Res. Appl. 30(1), Table 1: all 34 CIEDE2000 test pairs (L*a*b*) and the
    /// published ΔE00, 4 decimals. The same table Tools/color-references/generate_delta_e_references.py checks.
    static let sharmaPairs: [(SIMD3<Double>, SIMD3<Double>, Double)] = [
        (SIMD3(50.0000, 2.6772, -79.7751), SIMD3(50.0000, 0.0000, -82.7485), 2.0425),
        (SIMD3(50.0000, 3.1571, -77.2803), SIMD3(50.0000, 0.0000, -82.7485), 2.8615),
        (SIMD3(50.0000, 2.8361, -74.0200), SIMD3(50.0000, 0.0000, -82.7485), 3.4412),
        (SIMD3(50.0000, -1.3802, -84.2814), SIMD3(50.0000, 0.0000, -82.7485), 1.0000),
        (SIMD3(50.0000, -1.1848, -84.8006), SIMD3(50.0000, 0.0000, -82.7485), 1.0000),
        (SIMD3(50.0000, -0.9009, -85.5211), SIMD3(50.0000, 0.0000, -82.7485), 1.0000),
        (SIMD3(50.0000, 0.0000, 0.0000), SIMD3(50.0000, -1.0000, 2.0000), 2.3669),
        (SIMD3(50.0000, -1.0000, 2.0000), SIMD3(50.0000, 0.0000, 0.0000), 2.3669),
        (SIMD3(50.0000, 2.4900, -0.0010), SIMD3(50.0000, -2.4900, 0.0009), 7.1792),
        (SIMD3(50.0000, 2.4900, -0.0010), SIMD3(50.0000, -2.4900, 0.0010), 7.1792),
        (SIMD3(50.0000, 2.4900, -0.0010), SIMD3(50.0000, -2.4900, 0.0011), 7.2195),
        (SIMD3(50.0000, 2.4900, -0.0010), SIMD3(50.0000, -2.4900, 0.0012), 7.2195),
        (SIMD3(50.0000, -0.0010, 2.4900), SIMD3(50.0000, 0.0009, -2.4900), 4.8045),
        (SIMD3(50.0000, -0.0010, 2.4900), SIMD3(50.0000, 0.0010, -2.4900), 4.8045),
        (SIMD3(50.0000, -0.0010, 2.4900), SIMD3(50.0000, 0.0011, -2.4900), 4.7461),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(50.0000, 0.0000, -2.5000), 4.3065),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(73.0000, 25.0000, -18.0000), 27.1492),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(61.0000, -5.0000, 29.0000), 22.8977),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(56.0000, -27.0000, -3.0000), 31.9030),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(58.0000, 24.0000, 15.0000), 19.4535),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(50.0000, 3.1736, 0.5854), 1.0000),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(50.0000, 3.2972, 0.0000), 1.0000),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(50.0000, 1.8634, 0.5757), 1.0000),
        (SIMD3(50.0000, 2.5000, 0.0000), SIMD3(50.0000, 3.2592, 0.3350), 1.0000),
        (SIMD3(60.2574, -34.0099, 36.2677), SIMD3(60.4626, -34.1751, 39.4387), 1.2644),
        (SIMD3(63.0109, -31.0961, -5.8663), SIMD3(62.8187, -29.7946, -4.0864), 1.2630),
        (SIMD3(61.2901, 3.7196, -5.3901), SIMD3(61.4292, 2.2480, -4.9620), 1.8731),
        (SIMD3(35.0831, -44.1164, 3.7933), SIMD3(35.0232, -40.0716, 1.5901), 1.8645),
        (SIMD3(22.7233, 20.0904, -46.6940), SIMD3(23.0331, 14.9730, -42.5619), 2.0373),
        (SIMD3(36.4612, 47.8580, 18.3852), SIMD3(36.2715, 50.5065, 21.2231), 1.4146),
        (SIMD3(90.8027, -2.0831, 1.4410), SIMD3(91.1528, -1.6435, 0.0447), 1.4441),
        (SIMD3(90.9257, -0.5406, -0.9208), SIMD3(88.6381, -0.8985, -0.7239), 1.5381),
        (SIMD3(6.7747, -0.2908, -2.4247), SIMD3(5.8714, -0.0985, -2.2286), 0.6377),
        (SIMD3(2.0776, 0.0795, -1.1350), SIMD3(0.9033, -0.0636, -0.5514), 0.9082),
    ]

    @Test("CIEDE2000 reproduces all 34 Sharma, Wu & Dalal (2005) test pairs, in both orders")
    func deltaE2000MatchesSharmaTable() {
        for (i, (lab1, lab2, published)) in Self.sharmaPairs.enumerated() {
            let forward = LookMatchingMetrics.deltaE2000(lab1, lab2)
            let backward = LookMatchingMetrics.deltaE2000(lab2, lab1)
            #expect(abs(forward - published) <= 0.5e-4, "pair \(i + 1): \(forward) vs published \(published)")
            #expect(abs(forward - backward) < 1e-12, "pair \(i + 1) is not symmetric")
        }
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
        let roundTrip = LookMatchingMetrics.oklab(fromLinearP3: LookMatchingMetrics.linearP3(fromOKLab: lab))
        #expect(simd_reduce_max(simd_abs(roundTrip - lab)) < 1e-12)
    }

    /// SplitMix64 from seed 1234567: the reference sequence of Vigna's splitmix64.c (public domain), which the
    /// SWD slices depend on for run-to-run determinism.
    @Test("SplitMix64 reproduces its reference sequence")
    func splitMixMatchesReference() {
        var rng = LookMatchingMetrics.SplitMix64(seed: 1_234_567)
        let outputs = (0..<5).map { _ in rng.nextUInt64() }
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

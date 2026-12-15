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
        #expect(r1.markdownSummary().contains("monk-skin-tones"))
        #expect(r1.markdownSummary().contains("bright-neon"))
    }

    @Test("ΔE_ITP (BT.2124 PQ) and ΔE00 (Sharma 2005) match independent numeric references")
    func pairedMetricsSymmetryAndNumericReferences() {
        let a = SIMD3<Double>(0.42, 0.28, 0.16)
        let b = SIMD3<Double>(0.24, 0.51, 0.72)
        #expect(LookMatchingMetrics.deltaEITP(linearP3: a, a) == 0)
        #expect(LookMatchingMetrics.deltaE2000(linearP3: a, a) == 0)
        #expect(abs(LookMatchingMetrics.deltaEITP(linearP3: a, b) - LookMatchingMetrics.deltaEITP(linearP3: b, a)) < 1e-12)
        #expect(abs(LookMatchingMetrics.deltaE2000(linearP3: a, b) - LookMatchingMetrics.deltaE2000(linearP3: b, a)) < 1e-12)

        // Independent BT.2124 PQ reference: linear P3 red (1, 0, 0) vs blue (0, 0, 1) at 100 cd/m² ≈ 361.86.
        let redVsBlueITP = LookMatchingMetrics.deltaEITP(linearP3: SIMD3(1, 0, 0), SIMD3(0, 0, 1))
        #expect(abs(redVsBlueITP - 361.86) < 0.2, "expected BT.2124 PQ ΔE_ITP ≈ 361.86, got \(redVsBlueITP)")

        // Sharma, Wu & Dalal (2005) Table 1 published CIEDE2000 pairs (1, 4, 9, 16; matching delta-e.json).
        #expect(abs(LookMatchingMetrics.deltaE2000(SIMD3(50, 2.6772, -79.7751), SIMD3(50, 0, -82.7485)) - 2.04246) < 1e-4)
        #expect(abs(LookMatchingMetrics.deltaE2000(SIMD3(50, -1.3802, -84.2814), SIMD3(50, 0, -82.7485)) - 1.00000) < 1e-4)
        #expect(abs(LookMatchingMetrics.deltaE2000(SIMD3(50, 2.49, -0.001), SIMD3(50, -2.49, 0.0009)) - 7.17917) < 1e-4)
        #expect(abs(LookMatchingMetrics.deltaE2000(SIMD3(50, 2.5, 0.0), SIMD3(50, 0.0, -2.5)) - 4.30648) < 1e-4)
    }
}

import Foundation
import simd

/// Deterministic comparison between Jakob–Hanika (2019) and Peters Bounded MESE (2019)
/// across sRGB, Display P3, Rec.2020, HDR scene light, and smooth synthetic reflectances (MOV-205).
struct UpsamplingComparisonReport: Codable, Equatable, Sendable {
    struct GamutSummary: Codable, Equatable, Sendable {
        let gamut: SpectralGamut
        let method: SpectralUpsamplingMethod
        let sampleCount: Int
        let maxRGBError: Double
        let meanRGBError: Double
        let maxDeltaE76: Double
        let meanDeltaE76: Double
        let meanRoughness: Double
        let meanIterations: Double
        let allBoundedUnitInterval: Bool
    }

    struct SyntheticReflectanceSummary: Codable, Equatable, Sendable {
        let method: SpectralUpsamplingMethod
        let sampleCount: Int
        let meanSpectralRMSE: Double
        let maxSpectralRMSE: Double
        let maxRGBError: Double
    }

    let gridRangeNanometers: [Double]
    let gridStepNanometers: Double
    let illuminantKelvin: Double
    let gamutSummaries: [GamutSummary]
    let syntheticSummaries: [SyntheticReflectanceSummary]

    func markdownSummary() -> String {
        var lines: [String] = [
            "# Spectral Upsampling Comparison (MOV-205)",
            "",
            "Grid: \(Int(gridRangeNanometers[0]))–\(Int(gridRangeNanometers[1])) nm "
                + "(\(Int(gridStepNanometers)) nm step) · Illuminant: Planckian \(Int(illuminantKelvin)) K · "
                + "Observer: Wyman–Sloan–Shirley (2013) analytic CIE 1931 2°.",
            "",
            "## Gamut Round-Trip Accuracy (interior + HDR luminance-factored samples)",
            "",
            "| Gamut | Method | Samples | Max RGB err | Mean RGB err | Max ΔE76 | Mean ΔE76 | Roughness | Mean iter | In [0,1] |",
            "| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :---: |",
        ]
        for s in gamutSummaries {
            lines.append(
                String(
                    format: "| %@ | %@ | %d | %.2e | %.2e | %.4f | %.4f | %.4f | %.1f | %@ |",
                    s.gamut.rawValue, s.method.rawValue, s.sampleCount,
                    s.maxRGBError, s.meanRGBError, s.maxDeltaE76, s.meanDeltaE76,
                    s.meanRoughness, s.meanIterations, s.allBoundedUnitInterval ? "yes" : "NO"
                )
            )
        }
        lines += [
            "",
            "## Smooth Synthetic Reflectance Recovery (Gaussian/sigmoid curves, known ground truth)",
            "",
            "| Method | Samples | Mean spectral RMSE | Max spectral RMSE | Max RGB err |",
            "| --- | ---: | ---: | ---: | ---: |",
        ]
        for s in syntheticSummaries {
            lines.append(
                String(
                    format: "| %@ | %d | %.4f | %.4f | %.2e |",
                    s.method.rawValue, s.sampleCount, s.meanSpectralRMSE, s.maxSpectralRMSE, s.maxRGBError
                )
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

enum UpsamplingComparison {
    /// Deterministic interior + saturated + skin-like + HDR test colors for a gamut.
    static let standardTestColors: [SIMD3<Double>] = [
        // Neutrals
        SIMD3(0.05, 0.05, 0.05),
        SIMD3(0.18, 0.18, 0.18),
        SIMD3(0.50, 0.50, 0.50),
        SIMD3(0.90, 0.90, 0.90),
        // Interior primaries & secondaries (0.85 chroma, strictly inside reflectance solid)
        SIMD3(0.85, 0.05, 0.05),
        SIMD3(0.05, 0.85, 0.05),
        SIMD3(0.05, 0.05, 0.85),
        SIMD3(0.85, 0.85, 0.05),
        SIMD3(0.85, 0.05, 0.85),
        SIMD3(0.05, 0.85, 0.85),
        // Skin-like, foliage, sky, warm earth
        SIMD3(0.58, 0.36, 0.25),
        SIMD3(0.28, 0.15, 0.09),
        SIMD3(0.14, 0.30, 0.10),
        SIMD3(0.22, 0.46, 0.78),
        SIMD3(0.72, 0.34, 0.12),
        // HDR scene light (> 1.0, luminance-factored)
        SIMD3(3.50, 1.80, 0.40),
        SIMD3(0.60, 2.40, 4.20),
    ]

    /// Smooth synthetic reflectances (shifted Gaussians & sigmoids) with known spectral ground truth.
    static func syntheticReflectances(on grid: SpectralGrid) -> [[Double]] {
        let centers: [(center: Double, width: Double, base: Double, amp: Double)] = [
            (440, 45, 0.06, 0.72),
            (520, 50, 0.08, 0.68),
            (580, 55, 0.10, 0.75),
            (630, 50, 0.07, 0.78),
            (480, 70, 0.12, 0.55),
            (550, 80, 0.15, 0.60),
        ]
        var curves: [[Double]] = centers.map { spec in
            grid.wavelengths.map { lambda in
                let d = (lambda - spec.center) / spec.width
                return min(0.98, max(0.02, spec.base + spec.amp * exp(-0.5 * d * d)))
            }
        }
        // Add warm red-rise and cool blue-fall smooth cut-on/cut-off reflectances.
        for slope in [0.025, -0.025] {
            for midpoint in [520.0, 580.0] {
                curves.append(
                    grid.wavelengths.map { lambda in
                        let t = slope * (lambda - midpoint)
                        return 0.08 + 0.82 / (1 + exp(-t))
                    }
                )
            }
        }
        return curves
    }

    static func run(context: SpectralContext = SpectralContext()) -> UpsamplingComparisonReport {
        let jh = JakobHanikaUpsampler(context: context)
        let pm = PetersMeseUpsampler(context: context)

        func upsample(_ method: SpectralUpsamplingMethod, rgb: SIMD3<Double>, gamut: SpectralGamut) -> UpsampledSpectrum {
            switch method {
            case .jakobHanika: jh.upsample(rgb: rgb, gamut: gamut)
            case .petersMese: pm.upsample(rgb: rgb, gamut: gamut)
            }
        }

        var gamutSummaries: [UpsamplingComparisonReport.GamutSummary] = []
        for gamut in SpectralGamut.allCases {
            for method in SpectralUpsamplingMethod.allCases {
                let results = standardTestColors.map { upsample(method, rgb: $0, gamut: gamut) }
                let rgbErrors = results.map(\.roundTripRGBError)
                let deltaEs = results.map(\.roundTripDeltaE76)
                let roughnesses = results.map(\.roughness)
                let iterations = results.map { Double($0.iterations) }
                let allBounded = results.allSatisfy { r in r.reflectance.allSatisfy { $0 >= 0 && $0 <= 1 } }
                gamutSummaries.append(
                    .init(
                        gamut: gamut,
                        method: method,
                        sampleCount: results.count,
                        maxRGBError: rgbErrors.max() ?? 0,
                        meanRGBError: rgbErrors.reduce(0, +) / Double(results.count),
                        maxDeltaE76: deltaEs.max() ?? 0,
                        meanDeltaE76: deltaEs.reduce(0, +) / Double(results.count),
                        meanRoughness: roughnesses.reduce(0, +) / Double(results.count),
                        meanIterations: iterations.reduce(0, +) / Double(results.count),
                        allBoundedUnitInterval: allBounded
                    )
                )
            }
        }

        let groundTruths = syntheticReflectances(on: context.grid)
        var syntheticSummaries: [UpsamplingComparisonReport.SyntheticReflectanceSummary] = []
        for method in SpectralUpsamplingMethod.allCases {
            var rmses: [Double] = []
            var maxRGBErr = 0.0
            for truth in groundTruths {
                let rgb = context.rgb(fromReflectance: truth, gamut: .displayP3)
                let fit = upsample(method, rgb: rgb, gamut: .displayP3)
                maxRGBErr = max(maxRGBErr, fit.roundTripRGBError)
                let mse =
                    zip(truth, fit.reflectance).reduce(0.0) { acc, pair in
                        let d = pair.0 - pair.1
                        return acc + d * d
                    } / Double(truth.count)
                rmses.append(mse.squareRoot())
            }
            syntheticSummaries.append(
                .init(
                    method: method,
                    sampleCount: groundTruths.count,
                    meanSpectralRMSE: rmses.reduce(0, +) / Double(rmses.count),
                    maxSpectralRMSE: rmses.max() ?? 0,
                    maxRGBError: maxRGBErr
                )
            )
        }

        return UpsamplingComparisonReport(
            gridRangeNanometers: [context.grid.startNanometers, context.grid.endNanometers],
            gridStepNanometers: context.grid.stepNanometers,
            illuminantKelvin: context.illuminantKelvin,
            gamutSummaries: gamutSummaries,
            syntheticSummaries: syntheticSummaries
        )
    }
}

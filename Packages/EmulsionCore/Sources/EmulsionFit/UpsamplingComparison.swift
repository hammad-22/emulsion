import Foundation
import simd

/// Jakob–Hanika against Peters bounded MESE in sRGB, Display P3 and Rec.2020, on HDR light and on
/// smooth synthetic reflectances with known spectra (MOV-205).
struct UpsamplingComparisonReport: Codable, Equatable, Sendable {
    struct GamutSummary: Codable, Equatable, Sendable {
        let gamut: SpectralGamut
        let method: SpectralUpsamplingMethod
        let sampleCount: Int
        let convergedCount: Int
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

    let gridStartNanometers: Double
    let gridEndNanometers: Double
    let gridStepNanometers: Double
    let illuminantKelvin: Double
    let gamutSummaries: [GamutSummary]
    let syntheticSummaries: [SyntheticReflectanceSummary]

    func markdownSummary() -> String {
        var lines: [String] = [
            "# Spectral Upsampling Comparison (MOV-205)",
            "",
            "Grid: \(Int(gridStartNanometers))–\(Int(gridEndNanometers)) nm "
                + "(\(Int(gridStepNanometers)) nm step) · Illuminant: Planckian \(Int(illuminantKelvin.rounded())) K · "
                + "Observer: Wyman–Sloan–Shirley (2013) analytic CIE 1931 2°.",
            "RGB primaries use the illuminant-relative white point (not standard D65).",
            "",
            "## Gamut Round-Trip Accuracy (interior + saturated boundary + HDR luminance-factored samples)",
            "",
            "| Gamut | Method | Converged | Max RGB err | Mean RGB err | Max ΔE76 | Mean ΔE76 | Roughness | Mean iter | In [0,1] |",
            "| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :---: |",
        ]
        for s in gamutSummaries {
            lines.append(
                String(
                    format: "| %@ | %@ | %d/%d | %.2e | %.2e | %.4f | %.4f | %.4f | %.1f | %@ |",
                    s.gamut.rawValue, s.method.rawValue, s.convergedCount, s.sampleCount,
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
        // High-chroma primaries & secondaries (0.85 chroma: inside sRGB/P3 solid; 4 of 6 exceed the [0, 1] MacAdam boundary in Rec.2020)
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
        runWithTiming(context: context).report
    }

    /// Runs the comparison and returns both the deterministic report and a non-persisted timing summary.
    static func runWithTiming(context: SpectralContext = SpectralContext()) -> (
        report: UpsamplingComparisonReport, timingMarkdown: String
    ) {
        let clock = ContinuousClock()
        let upsamplers = SpectralUpsamplingMethod.allCases.map { SpectralUpsampler(method: $0, context: context) }
        var elapsedByMethod: [SpectralUpsamplingMethod: Duration] = [:]
        var samplesByMethod: [SpectralUpsamplingMethod: Int] = [:]

        let gamutSummaries = SpectralGamut.allCases.flatMap { gamut in
            upsamplers.map { upsampler in
                let start = clock.now
                let results = standardTestColors.map { upsampler.upsample(rgb: $0, gamut: gamut) }
                elapsedByMethod[upsampler.method, default: .zero] += clock.now - start
                samplesByMethod[upsampler.method, default: 0] += results.count
                let rgbErrors = results.map(\.roundTripRGBError)
                let deltaEs = results.map(\.roundTripDeltaE76)
                return UpsamplingComparisonReport.GamutSummary(
                    gamut: gamut,
                    method: upsampler.method,
                    sampleCount: results.count,
                    convergedCount: results.count(where: \.converged),
                    maxRGBError: rgbErrors.max() ?? 0,
                    meanRGBError: rgbErrors.mean,
                    maxDeltaE76: deltaEs.max() ?? 0,
                    meanDeltaE76: deltaEs.mean,
                    meanRoughness: results.map(\.roughness).mean,
                    meanIterations: results.map { Double($0.iterations) }.mean,
                    allBoundedUnitInterval: results.allSatisfy { $0.reflectance.allSatisfy { (0...1).contains($0) } }
                )
            }
        }

        let groundTruths = syntheticReflectances(on: context.grid)
        let syntheticSummaries = upsamplers.map { upsampler in
            let start = clock.now
            let fits = groundTruths.map { upsampler.upsample(rgb: context.rgb(fromReflectance: $0, gamut: .displayP3), gamut: .displayP3) }
            elapsedByMethod[upsampler.method, default: .zero] += clock.now - start
            samplesByMethod[upsampler.method, default: 0] += fits.count
            let rmses = zip(groundTruths, fits).map { truth, fit in zip(truth, fit.reflectance).map(-).rms }
            return UpsamplingComparisonReport.SyntheticReflectanceSummary(
                method: upsampler.method,
                sampleCount: groundTruths.count,
                meanSpectralRMSE: rmses.mean,
                maxSpectralRMSE: rmses.max() ?? 0,
                maxRGBError: fits.map(\.roundTripRGBError).max() ?? 0
            )
        }

        let report = UpsamplingComparisonReport(
            gridStartNanometers: context.grid.startNanometers,
            gridEndNanometers: context.grid.endNanometers,
            gridStepNanometers: context.grid.stepNanometers,
            illuminantKelvin: context.illuminantKelvin,
            gamutSummaries: gamutSummaries,
            syntheticSummaries: syntheticSummaries
        )

        var timingLines = [
            "",
            "## Timing (local run, excluded from deterministic --out files)",
            "",
            "| Method | Samples | Total ms | Mean µs/sample |",
            "| --- | ---: | ---: | ---: |",
        ]
        for method in SpectralUpsamplingMethod.allCases {
            let duration = elapsedByMethod[method, default: .zero]
            let totalSeconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
            let count = max(1, samplesByMethod[method, default: 0])
            timingLines.append(
                String(
                    format: "| %@ | %d | %.2f | %.1f |",
                    method.rawValue, count, totalSeconds * 1e3, totalSeconds * 1e6 / Double(count)
                )
            )
        }
        return (report, timingLines.joined(separator: "\n") + "\n")
    }
}

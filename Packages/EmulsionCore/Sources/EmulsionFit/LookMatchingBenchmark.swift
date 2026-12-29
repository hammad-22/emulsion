import EmulsionCore
import Foundation
import simd

/// Compact parametric film recipe for synthetic look-matching recovery benchmarks (MOV-209): exactly the arguments
/// `FilmModel.render` takes, so a fitted recipe can be one no user edit produces. Leaves out the rating and exposure
/// the renderer adds for an edit's film speed.
struct LookMatchingRecipe: Codable, Sendable, Equatable {
    let exposureStops: Double
    /// Printer lights, log10 (as `FilmModel.render` takes them).
    let printerLights: SIMD3<Double>
    let saturation: Double

    init(exposureStops: Double = 0, printerLights: SIMD3<Double> = .zero, saturation: Double = 1) {
        (self.exposureStops, self.printerLights, self.saturation) = (exposureStops, printerLights, saturation)
    }

    /// The displayed print of one scene color, as the film kernel renders it (`LookMatchingRenderTests`).
    func apply(to sceneLinearP3: SIMD3<Double>, model: FilmModel) -> SIMD3<Double> {
        let exposed = sceneLinearP3 * pow(2.0, exposureStops)
        return OutputGamut.fitP3(model.render(exposed, lights: printerLights, saturation: saturation))
    }
}

/// Deterministic held-out evaluation report for synthetic look-matching recovery (MOV-209).
struct LookMatchingEvaluationReport: Codable, Sendable, Equatable {
    enum SceneCategory: String, CaseIterable, Codable, Sendable {
        case neutralAndSnow = "neutral-and-snow"
        case skinTones = "skin-tones"
        case foliage = "foliage"
        case brightNeon = "bright-neon"

        /// Held-out scene-linear Display P3 samples: synthetic and illustrative, chosen by hand, not measured. Kept
        /// disjoint from `LookMatchingBenchmark.fittingScenes` so look fitters are evaluated on unseen content.
        var heldOutScenes: [SIMD3<Double>] {
            switch self {
            case .neutralAndSnow:
                [
                    SIMD3(0.02, 0.02, 0.02),
                    SIMD3(0.06, 0.06, 0.06),
                    SIMD3(0.18, 0.18, 0.18),
                    SIMD3(0.45, 0.46, 0.48),
                    SIMD3(0.88, 0.90, 0.94),  // sunlit snow highlight
                    SIMD3(1.60, 1.65, 1.72),  // bright snow over diffuse white
                ]
            case .skinTones:
                [
                    // A ten-step light-to-deep skin ramp (scene Y ≈ 0.58 down to 0.03). Not the published Monk Skin Tone
                    // swatches, and it stops short of their lightest steps: illustrative only.
                    SIMD3(0.68, 0.56, 0.47),
                    SIMD3(0.60, 0.47, 0.37),
                    SIMD3(0.52, 0.39, 0.29),
                    SIMD3(0.43, 0.31, 0.22),
                    SIMD3(0.34, 0.23, 0.16),
                    SIMD3(0.26, 0.17, 0.11),
                    SIMD3(0.19, 0.12, 0.075),
                    SIMD3(0.13, 0.080, 0.050),
                    SIMD3(0.085, 0.052, 0.034),
                    SIMD3(0.050, 0.032, 0.022),
                ]
            case .foliage:
                [
                    SIMD3(0.04, 0.10, 0.03),
                    SIMD3(0.09, 0.19, 0.05),
                    SIMD3(0.15, 0.28, 0.07),
                    SIMD3(0.22, 0.34, 0.10),
                    SIMD3(0.12, 0.16, 0.06),
                    SIMD3(0.28, 0.24, 0.08),
                ]
            case .brightNeon:
                [
                    SIMD3(2.40, 0.15, 0.35),  // red-magenta neon
                    SIMD3(0.12, 2.10, 0.45),  // green neon
                    SIMD3(0.18, 0.55, 2.60),  // blue-cyan neon
                    SIMD3(2.80, 1.35, 0.10),  // amber sodium lamp
                    SIMD3(1.90, 0.18, 2.20),  // violet neon
                    SIMD3(0.15, 2.40, 2.10),  // cyan neon
                ]
            }
        }
    }

    /// The metrics between ground-truth and candidate renders of one set of scenes.
    struct Metrics: Codable, Sendable, Equatable {
        let sampleCount: Int
        /// nil when a render is not finite (the distribution metrics refuse it).
        let oklabSWD: Double?
        let luminanceQuantileL1: Double?
        let meanDeltaE00: Double
        let maxDeltaE00: Double
        let meanDeltaEITP: Double
        let maxDeltaEITP: Double

        init(truth: [SIMD3<Double>], candidate: [SIMD3<Double>], deltaE00: [Double], deltaEITP: [Double]) {
            sampleCount = truth.count
            oklabSWD = LookMatchingMetrics.slicedWassersteinOKLab(linearP3: truth, candidate)
            luminanceQuantileL1 = LookMatchingMetrics.luminanceQuantileL1(linearP3: truth, candidate)
            (meanDeltaE00, maxDeltaE00) = (deltaE00.mean, deltaE00.max() ?? 0)
            (meanDeltaEITP, maxDeltaEITP) = (deltaEITP.mean, deltaEITP.max() ?? 0)
        }

        func markdownRow(_ label: String) -> String {
            func cell(_ value: Double?) -> String { value.map { String(format: "%.5f", $0) } ?? "n/a" }
            return "| \(label) | \(sampleCount) | \(cell(oklabSWD)) | \(cell(luminanceQuantileL1)) "
                + String(format: "| %.3f | %.3f | %.3f | %.3f |", meanDeltaE00, maxDeltaE00, meanDeltaEITP, maxDeltaEITP)
        }
    }

    struct CategorySummary: Codable, Sendable, Equatable {
        let category: SceneCategory
        let metrics: Metrics
    }

    let stockName: String
    let groundTruth: LookMatchingRecipe
    let candidate: LookMatchingRecipe
    let sliceCount: Int
    let overall: Metrics
    let categories: [CategorySummary]

    func markdownSummary() -> String {
        let lines =
            [
                "# Look-Matching Synthetic Recovery Evaluation (MOV-209)",
                "",
                "Stock: `\(stockName)` · Slices: \(sliceCount)",
                "",
                "| Category | Samples | OKLab SWD | Lum q-L1 | Mean ΔE00 | Max ΔE00 | Mean ΔE_ITP | Max ΔE_ITP |",
                "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
                overall.markdownRow("**overall**"),
            ] + categories.map { $0.metrics.markdownRow($0.category.rawValue) }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Disjoint train / held-out synthetic scene palettes and evaluation runner for MOV-209 & MOV-210.
enum LookMatchingBenchmark {
    /// Disjoint synthetic scenes intended for fitting (no color shared with any `SceneCategory.heldOutScenes`).
    static let fittingScenes: [SIMD3<Double>] = [
        SIMD3(0.03, 0.03, 0.03),
        SIMD3(0.12, 0.12, 0.12),
        SIMD3(0.32, 0.32, 0.32),
        SIMD3(0.70, 0.72, 0.74),
        SIMD3(0.48, 0.35, 0.26),
        SIMD3(0.23, 0.14, 0.09),
        SIMD3(0.11, 0.24, 0.07),
        SIMD3(0.16, 0.36, 0.62),
        SIMD3(0.62, 0.26, 0.10),
        SIMD3(1.80, 0.90, 0.25),
    ]

    /// Renders every held-out scene with the ground truth on `model` and the candidate on `candidateModel` (default
    /// `model`), and reports the metrics per category and over all scenes.
    static func evaluate(
        model: FilmModel,
        candidateModel: FilmModel? = nil,
        stockName: String = "default",
        groundTruth: LookMatchingRecipe,
        candidate: LookMatchingRecipe
    ) -> LookMatchingEvaluationReport {
        typealias Report = LookMatchingEvaluationReport
        var categories: [Report.CategorySummary] = []
        var (allTruth, allCandidate, allDeltaE00, allDeltaEITP) = ([SIMD3<Double>](), [SIMD3<Double>](), [Double](), [Double]())
        for category in Report.SceneCategory.allCases {
            let scenes = category.heldOutScenes
            let truth = scenes.map { groundTruth.apply(to: $0, model: model) }
            let rendered = scenes.map { candidate.apply(to: $0, model: candidateModel ?? model) }
            let deltaE00 = zip(truth, rendered).map { LookMatchingMetrics.deltaE2000(linearP3: $0, $1) }
            let deltaEITP = zip(truth, rendered).map { LookMatchingMetrics.deltaEITP(linearP3: $0, $1) }
            let metrics = Report.Metrics(truth: truth, candidate: rendered, deltaE00: deltaE00, deltaEITP: deltaEITP)
            categories.append(Report.CategorySummary(category: category, metrics: metrics))
            allTruth += truth
            allCandidate += rendered
            allDeltaE00 += deltaE00
            allDeltaEITP += deltaEITP
        }
        return Report(
            stockName: stockName,
            groundTruth: groundTruth,
            candidate: candidate,
            sliceCount: LookMatchingMetrics.defaultSliceCount,
            overall: .init(truth: allTruth, candidate: allCandidate, deltaE00: allDeltaE00, deltaEITP: allDeltaEITP),
            categories: categories
        )
    }
}

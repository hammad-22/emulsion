import EmulsionCore
import Foundation
import simd

/// Compact parametric film recipe for synthetic look-matching recovery benchmarks (MOV-209).
struct LookMatchingRecipe: Codable, Sendable, Equatable {
    let exposureStops: Double
    let printerLights: [Double]
    let saturation: Double

    init(exposureStops: Double = 0, printerLights: SIMD3<Double> = .zero, saturation: Double = 1) {
        self.exposureStops = exposureStops
        self.printerLights = [printerLights.x, printerLights.y, printerLights.z]
        self.saturation = saturation
    }

    var printerLightsVector: SIMD3<Double> {
        SIMD3(
            printerLights.count > 0 ? printerLights[0] : 0,
            printerLights.count > 1 ? printerLights[1] : 0,
            printerLights.count > 2 ? printerLights[2] : 0
        )
    }

    func apply(to sceneLinearP3: SIMD3<Double>, model: FilmModel) -> SIMD3<Double> {
        let exposed = sceneLinearP3 * pow(2.0, exposureStops)
        let rendered = model.render(exposed, lights: printerLightsVector, saturation: saturation)
        // Mirror the kernel's output gamut compression (`fitP3`) so saturated / bright-neon scenes match real renders.
        return LookMatchingMetrics.fitP3(rendered)
    }
}

/// Deterministic held-out evaluation report for synthetic look-matching recovery (MOV-209).
struct LookMatchingEvaluationReport: Codable, Sendable, Equatable {
    enum SceneCategory: String, CaseIterable, Codable, Sendable {
        case neutralAndSnow = "neutral-and-snow"
        case monkSkinTones = "monk-skin-tones"
        case foliage = "foliage"
        case brightNeon = "bright-neon"
    }

    struct CategorySummary: Codable, Sendable, Equatable {
        let category: SceneCategory
        let sampleCount: Int
        let oklabSWD: Double
        let luminanceQuantileL1: Double
        let meanDeltaE00: Double
        let maxDeltaE00: Double
        let meanDeltaEITP: Double
        let maxDeltaEITP: Double
    }

    let stockName: String
    let groundTruth: LookMatchingRecipe
    let candidate: LookMatchingRecipe
    let sliceCount: Int
    let overallOKLabSWD: Double
    let overallLuminanceQuantileL1: Double
    let overallMeanDeltaE00: Double
    let overallMaxDeltaE00: Double
    let overallMeanDeltaEITP: Double
    let overallMaxDeltaEITP: Double
    let categories: [CategorySummary]

    func markdownSummary() -> String {
        var lines = [
            "# Look-Matching Synthetic Recovery Evaluation (MOV-209)",
            "",
            "Stock: `\(stockName)` · Slices: \(sliceCount)",
            "",
            "| Category | Samples | OKLab SWD | Lum q-L1 | Mean ΔE00 | Max ΔE00 | Mean ΔE_ITP | Max ΔE_ITP |",
            "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
            String(
                format: "| **overall** | %d | %.5f | %.5f | %.3f | %.3f | %.3f | %.3f |",
                categories.reduce(0) { $0 + $1.sampleCount },
                overallOKLabSWD, overallLuminanceQuantileL1,
                overallMeanDeltaE00, overallMaxDeltaE00,
                overallMeanDeltaEITP, overallMaxDeltaEITP
            ),
        ]
        for c in categories {
            lines.append(
                String(
                    format: "| %@ | %d | %.5f | %.5f | %.3f | %.3f | %.3f | %.3f |",
                    c.category.rawValue, c.sampleCount,
                    c.oklabSWD, c.luminanceQuantileL1,
                    c.meanDeltaE00, c.maxDeltaE00,
                    c.meanDeltaEITP, c.maxDeltaEITP
                )
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Disjoint train / held-out synthetic scene palettes and evaluation runner for MOV-209 & MOV-210.
enum LookMatchingBenchmark {
    /// Held-out scene-linear Display P3 samples covering neutral/snow, Monk Skin Tones (1–10), foliage, and bright neon.
    /// Kept disjoint from `fittingScenes` so look fitters are evaluated on unseen content.
    static let heldOutScenes: [LookMatchingEvaluationReport.SceneCategory: [SIMD3<Double>]] = [
        .neutralAndSnow: [
            SIMD3(0.02, 0.02, 0.02),
            SIMD3(0.06, 0.06, 0.06),
            SIMD3(0.18, 0.18, 0.18),
            SIMD3(0.45, 0.46, 0.48),
            SIMD3(0.88, 0.90, 0.94),  // sunlit snow highlight
            SIMD3(1.60, 1.65, 1.72),  // bright snow over diffuse white
        ],
        .monkSkinTones: [
            // Ten-step Monk Skin Tone luminance/chroma span in scene-linear Display P3 (lightest MST-1 to deepest MST-10).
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
        ],
        .foliage: [
            SIMD3(0.04, 0.10, 0.03),
            SIMD3(0.09, 0.19, 0.05),
            SIMD3(0.15, 0.28, 0.07),
            SIMD3(0.22, 0.34, 0.10),
            SIMD3(0.12, 0.16, 0.06),
            SIMD3(0.28, 0.24, 0.08),
        ],
        .brightNeon: [
            SIMD3(2.40, 0.15, 0.35),  // red-magenta neon
            SIMD3(0.12, 2.10, 0.45),  // green neon
            SIMD3(0.18, 0.55, 2.60),  // blue-cyan neon
            SIMD3(2.80, 1.35, 0.10),  // amber sodium lamp
            SIMD3(1.90, 0.18, 2.20),  // violet neon
            SIMD3(0.15, 2.40, 2.10),  // cyan neon
        ],
    ]

    /// Disjoint synthetic scenes intended for fitting (no shared RGB vectors with `heldOutScenes`).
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

    static func evaluate(
        model: FilmModel,
        candidateModel: FilmModel? = nil,
        stockName: String = "default",
        groundTruth: LookMatchingRecipe,
        candidate: LookMatchingRecipe,
        sliceCount: Int = 64,
        seed: UInt64 = 0xE11A_2090_57D0_0001
    ) -> LookMatchingEvaluationReport {
        let evalCandidateModel = candidateModel ?? model
        var allTruth: [SIMD3<Double>] = []
        var allCand: [SIMD3<Double>] = []
        var summaries: [LookMatchingEvaluationReport.CategorySummary] = []

        for category in LookMatchingEvaluationReport.SceneCategory.allCases {
            let scenes = heldOutScenes[category] ?? []
            let truthRendered = scenes.map { groundTruth.apply(to: $0, model: model) }
            let candRendered = scenes.map { candidate.apply(to: $0, model: evalCandidateModel) }
            allTruth.append(contentsOf: truthRendered)
            allCand.append(contentsOf: candRendered)

            let de00 = zip(truthRendered, candRendered).map { LookMatchingMetrics.deltaE2000(linearP3: $0, $1) }
            let deITP = zip(truthRendered, candRendered).map { LookMatchingMetrics.deltaEITP(linearP3: $0, $1) }
            summaries.append(
                LookMatchingEvaluationReport.CategorySummary(
                    category: category,
                    sampleCount: scenes.count,
                    oklabSWD: LookMatchingMetrics.slicedWassersteinOKLab(
                        linearP3: truthRendered, candRendered, sliceCount: sliceCount, seed: seed
                    ) ?? .nan,
                    luminanceQuantileL1: LookMatchingMetrics.luminanceQuantileL1(linearP3: truthRendered, candRendered) ?? .nan,
                    meanDeltaE00: de00.mean,
                    maxDeltaE00: de00.max() ?? 0,
                    meanDeltaEITP: deITP.mean,
                    maxDeltaEITP: deITP.max() ?? 0
                )
            )
        }

        let overallDE00 = zip(allTruth, allCand).map { LookMatchingMetrics.deltaE2000(linearP3: $0, $1) }
        let overallDEITP = zip(allTruth, allCand).map { LookMatchingMetrics.deltaEITP(linearP3: $0, $1) }

        return LookMatchingEvaluationReport(
            stockName: stockName,
            groundTruth: groundTruth,
            candidate: candidate,
            sliceCount: sliceCount,
            overallOKLabSWD: LookMatchingMetrics.slicedWassersteinOKLab(
                linearP3: allTruth, allCand, sliceCount: sliceCount, seed: seed
            ) ?? .nan,
            overallLuminanceQuantileL1: LookMatchingMetrics.luminanceQuantileL1(linearP3: allTruth, allCand) ?? .nan,
            overallMeanDeltaE00: overallDE00.mean,
            overallMaxDeltaE00: overallDE00.max() ?? 0,
            overallMeanDeltaEITP: overallDEITP.mean,
            overallMaxDeltaEITP: overallDEITP.max() ?? 0,
            categories: summaries
        )
    }
}

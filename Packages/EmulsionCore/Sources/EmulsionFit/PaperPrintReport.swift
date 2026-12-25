import Foundation

/// What `emulsion-fit paper` computes for a reflection paper (docs/CONSTANTS.md, "PaperPrintReport").
struct PaperPrintReport: Codable, Sendable, Equatable {
    let tool: String
    let paper: String
    let source: StockManifest.Source
    /// SHA-256 of each traced chart read, by chart kind.
    let chartSHA256: [String: String]
    let standards: [StandardsManifest.Entry]
    let notes: [String]
    let refractiveIndex: Double
    let surfaceReflectance: Double
    let dyeCurves: PaperDyeCurves
    let dyeCurvesChosenBy: Choice
    /// One per possible reading of the dye chart; empty when the sheet draws no neutral.
    let neutralChecks: [NeutralCheck]
    /// Per channel, red, green, blue.
    let chartMinimumDensity: [Double]
    let modelMinimumDensity: [Double]
    let baseWavelengths: [Double]
    let baseReflectance: [Double]
    let curves: [PaperCurveFit]
    /// Status A density above minimum: chart minus fitted curves read through the dyes.
    let curveResiduals: PrintingDensityConversion.Residuals
    let engineForm: EngineForm
    let negative: NegativePrinting
    /// r(t) for the engine stage, at even steps of u = 1 − √(1 − t).
    let internalReflectanceTable: [Double]
    let neutralScale: [Sample]

    enum Choice: String, Codable, Sendable { case commandLine, neutralCheck, inconclusiveNeutralCheck, assumption }

    /// The best reading must beat the others by this RMS, density; under the smallest synthetic gap, 0.017.
    static let decisiveRMSGap = 0.01

    /// How well the dyes, read one way, add up to the sheet's neutral, in the density the sheet plots.
    struct NeutralCheck: Codable, Sendable, Equatable {
        let dyeCurves: PaperDyeCurves
        /// Cyan, magenta, yellow, relative to the chart's own dye curves.
        let amounts: [Double]
        let rms: Double
        let maxAbsResidual: Double
        let wavelengthOfMax: Double
    }

    /// Reflection density per channel from single-pass density M·c over a flat base: what a per-channel engine stage computes.
    struct EngineForm: Codable, Sendable, Equatable {
        /// Rows red, green, blue; columns cyan, magenta, yellow amounts.
        let matrix: [[Double]]
        let baseReflectance: [Double]
        let neutralScale: PrintingDensityConversion.Residuals
        let lattice: PrintingDensityConversion.Residuals
    }

    struct NegativePrinting: Codable, Sendable, Equatable {
        let stock: String
        let conversions: NegativeDyeSetReport.ConversionSet
        /// Largest entry change of the engine's matrix from cinema printing density (APD) to this paper's.
        let matrixChangeFromAcademy: Double
    }

    struct Sample: Codable, Sendable, Equatable {
        let logExposure: Double
        /// Above each channel's lowest traced density.
        let statusA: [Double]
        /// Cyan, magenta, yellow: single-pass density at each dye's peak.
        let dyeAmounts: [Double]
    }

    static let notes = [
        "Computed from digitized datasheet curves through the standards' responsivities; not a measurement of paper, and not yet "
            + "checked against real prints.",
        "Dye amounts are single-pass: the reflection equation adds the internal bounces, so never use them as reflection density.",
        "Assumed: the surface reflectance, a base spectrum drawn through the three minimum densities, an unfiltered tungsten "
            + "enlarger, and that the dye chart plots densities at their true level.",
    ]
}

/// What `emulsion-fit slide` computes for a slide (reversal) film (docs/CONSTANTS.md, "SlideFilmReport").
struct SlideFilmReport: Codable, Sendable, Equatable {
    let tool: String
    let film: String
    let source: StockManifest.Source
    /// SHA-256 of each traced chart read, by chart kind.
    let chartSHA256: [String: String]
    let standards: [StandardsManifest.Entry]
    let notes: [String]
    /// log10 exposure on the chart that the curves count as 0.
    let midGrayLogExposure: Double
    /// nil when the sheet draws no neutral.
    let neutralCheck: NeutralCheck?
    /// Per channel, red, green, blue.
    let chartMinimumDensity: [Double]
    let modelMinimumDensity: [Double]
    let baseWavelengths: [Double]
    let baseDensity: [Double]
    let curves: [SlideCurveFit]
    /// Status A density above minimum: chart minus fitted curves read through the dyes.
    let curveResiduals: PrintingDensityConversion.Residuals
    let bins: Bins
    let viewing: [SlideViewing]
    let neutralScale: [Sample]
    /// The film with our own dye curves in place of the traced ones.
    let parameters: SlideFilmParameters
    /// One per band count tried, fewest first; `parameters` has the chosen one.
    let bandTrials: [SlideColorShift]
    /// Band counts whose dyes couldn't rebuild the film.
    let failedBandCounts: [Int]

    /// How well the dyes add up to the sheet's neutral over 400–700 nm (`DyeSumCheck`).
    struct NeutralCheck: Codable, Sendable, Equatable {
        /// Cyan, magenta, yellow, relative to the chart's own dye curves.
        let amounts: [Double]
        let rms: Double
        let maxAbsResidual: Double
        let wavelengthOfMax: Double
        let meetsTarget: Bool
    }

    /// The dye set at the viewing step's wavelengths.
    struct Bins: Codable, Sendable, Equatable {
        let wavelengths: [Double]
        let baseDensity: [Double]
        /// Cyan, magenta, yellow, each 1 at its 5 nm peak.
        let dyes: [[Double]]
    }

    struct Sample: Codable, Sendable, Equatable {
        /// As the chart plots it.
        let logExposure: Double
        /// Above each channel's lowest traced density.
        let statusA: [Double]
        /// Cyan, magenta, yellow: density at each dye's peak.
        let dyeAmounts: [Double]
    }

    static let notes = [
        "Computed from digitized datasheet curves through the standards' responsivities; not a measurement of film, and not yet "
            + "checked against real slides.",
        "Assumed: a base spectrum drawn through the three minimum densities, dye curves plotted above the base, and blackbodies "
            + "for the viewing lights.",
        "Mid-gray is an approximate anchor: it shifts the curves' exposures only.",
        "Per dye, amount = offset + curve(x), x = log10 exposure − midGrayLogExposure.",
    ]
}

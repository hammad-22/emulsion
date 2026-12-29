/// A slide film as fitted numbers only, safe to publish (docs/DECISIONS.md, 26 December 2026): no traced samples.
struct SlideFilmParameters: Codable, Sendable, Equatable {
    /// Largest Delta E76 the fitted dyes should add, about where a side-by-side difference starts to show.
    static let targetMaxDeltaE76 = 1.0

    let tool: String
    let film: String
    let source: StockManifest.Source
    let chartSHA256: [String: String]
    let standards: [StandardsManifest.Entry]
    let notes: [String]
    let midGrayLogExposure: Double
    let baseWavelengths: [Double]
    let baseDensity: [Double]
    let dyes: [SlideDyeFit]
    /// Fitted to amounts of these dyes, so they differ a little from the report's own curves.
    let curves: [SlideCurveFit]
    /// Status A density above minimum: chart minus these curves read through these dyes.
    let curveResiduals: PrintingDensityConversion.Residuals
    let bins: SlideFilmReport.Bins
    let colorShift: SlideColorShift

    static let notes = [
        "The dye bands are our own smooth curves, fitted to a published datasheet; no point of the sheet's curves is included.",
        "Per dye, density at a wavelength = amount · Σ height · exp(−½((wavelength − center)/width)²), with the short width below "
            + "the center and the long width above it.",
    ]
}

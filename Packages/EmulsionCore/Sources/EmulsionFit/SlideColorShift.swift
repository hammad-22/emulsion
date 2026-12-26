/// How far a slide's colors move when fitted dyes stand in for the traced ones (docs/CONSTANTS.md, "SlideColorShift").
struct SlideColorShift: Codable, Sendable, Equatable {
    /// CIE 1976 color differences from the traced dyes at 5 nm.
    struct Difference: Codable, Sendable, Equatable {
        let light: SlideViewing.Light
        /// The fitted dyes at 5 nm, so only the dye shapes differ.
        let rmsDeltaE76: Double
        let maxDeltaE76: Double
        /// The fitted dyes through the engine's 16 wavelengths.
        let binnedRMSDeltaE76: Double
        let binnedMaxDeltaE76: Double
    }

    static let exposuresPerDye = 9

    /// The most bands any dye uses.
    let bandCount: Int
    let differences: [Difference]

    var maxDeltaE76: Double { differences.map(\.maxDeltaE76).max() ?? 0 }

    /// Both dye sets develop the same exposures, each with amounts solved from the sheet's neutral scale; every
    /// combination of three layer exposures gives one color.
    static func comparing(
        fitted: NegativeDyeSet, _ fittedScale: [SlideFilmReport.Sample], bandCount: Int, traced: NegativeDyeSet,
        _ tracedScale: [SlideFilmReport.Sample]
    ) -> SlideColorShift {
        let expectedAmounts = combinations(tracedScale)
        let amounts = combinations(fittedScale)
        let differences = SlideViewing.Light.allCases.map { light in
            let expected = SlideViewing.colors(traced, expectedAmounts, on: .standard, light: light)
            let fine = SlideViewing.deltaE76(expected, SlideViewing.colors(fitted, amounts, on: .standard, light: light))
            let binned = SlideViewing.deltaE76(expected, SlideViewing.colors(fitted, amounts, on: SlideViewing.bins, light: light))
            return Difference(
                light: light, rmsDeltaE76: fine.rms, maxDeltaE76: fine.maxAbs, binnedRMSDeltaE76: binned.rms,
                binnedMaxDeltaE76: binned.maxAbs)
        }
        return SlideColorShift(bandCount: bandCount, differences: differences)
    }

    private static func combinations(_ scale: [SlideFilmReport.Sample]) -> [[Double]] {
        let picked = (0..<exposuresPerDye).map { scale[$0 * (scale.count - 1) / (exposuresPerDye - 1)].dyeAmounts }
        return picked.flatMap { c in picked.flatMap { m in picked.map { y in [c[0], m[1], y[2]] } } }
    }
}

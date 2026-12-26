import Foundation

/// One slide dye's density over wavelength as a few smooth bands of our own, fitted to the sheet's curve
/// (docs/CONSTANTS.md, "SlideDyeFit").
struct SlideDyeFit: Codable, Sendable, Equatable {
    /// A Gaussian with its own width on each side of the center, nm.
    struct Band: Codable, Sendable, Equatable {
        let center: Double
        let height: Double
        let shortWidth: Double
        let longWidth: Double

        func density(at wavelength: Double) -> Double {
            let distance = (wavelength - center) / (wavelength < center ? shortWidth : longWidth)
            return height * exp(-0.5 * distance * distance)
        }
    }

    static let bandLimit = 4
    /// Of a dye's peak; about what tracing can resolve, so a further band would fit noise.
    static let closeEnough = 1e-3
    /// How far outside the traced span a band may be centered, nm.
    static let centerMargin = 60.0
    /// Above 0, where a band's center and widths would stop mattering and the fit couldn't be solved.
    static let heightBounds = 1e-4...1.5
    static let widthBounds = 5.0...150.0
    static let startingWidth = 30.0

    let dye: NegativeDyeSet.Dye
    let bands: [Band]
    /// Traced minus fitted, of the dye's peak.
    let rms: Double
    let maxAbs: Double
    let termination: LeastSquares.Termination

    func density(at wavelength: Double) -> Double { bands.reduce(0) { $0 + $1.density(at: wavelength) } }

    /// Fits with one band, two, and so on, each starting from the last; stops early once one is close enough.
    static func fittings(_ dye: NegativeDyeSet.Dye, _ curve: DigitizedCurve) -> [SlideDyeFit] {
        guard let first = curve.x.first, let last = curve.x.last else { return [] }
        let centers = (first - centerMargin)...(last + centerMargin)
        var fits: [SlideDyeFit] = []
        var start: [Double] = []
        var residuals = curve.y
        while fits.count < bandLimit, (fits.last?.maxAbs ?? .infinity) > closeEnough {
            guard let worst = residuals.indices.max(by: { residuals[$0] < residuals[$1] }) else { break }
            start += [curve.x[worst], residuals[worst], startingWidth, startingWidth]
            let bounds = (0...fits.count).flatMap { _ in [centers, heightBounds, widthBounds, widthBounds] }
            let result = LeastSquares(
                lower: bounds.map(\.lowerBound), upper: bounds.map(\.upperBound),
                residuals: { p in
                    let bands = Self.bands(p)
                    return zip(curve.x, curve.y).map { x, y in y - bands.reduce(0) { $0 + $1.density(at: x) } }
                }
            ).minimize(from: start)
            fits.append(
                SlideDyeFit(
                    dye: dye, bands: bands(result.parameters).sorted { $0.center < $1.center }, rms: result.residuals.rms,
                    maxAbs: result.residuals.maxAbs, termination: result.termination))
            start = result.parameters
            residuals = result.residuals
        }
        return fits
    }

    private static func bands(_ p: [Double]) -> [Band] {
        stride(from: 0, to: p.count, by: 4).map { Band(center: p[$0], height: p[$0 + 1], shortWidth: p[$0 + 2], longWidth: p[$0 + 3]) }
    }
}

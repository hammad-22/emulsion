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
    /// Residual per unit a solver parameter moves from its start (a unit is `startingWidth`, or a peak's height). It
    /// decides only what no sample does, such as the shape of a spare band past the end of the trace.
    static let startPull = 3e-5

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
            start += parameters(
                Band(center: curve.x[worst], height: residuals[worst], shortWidth: startingWidth, longWidth: startingWidth))
            let corners = [\ClosedRange<Double>.lowerBound, \ClosedRange<Double>.upperBound].map { bound in
                parameters(
                    Band(
                        center: centers[keyPath: bound], height: heightBounds[keyPath: bound], shortWidth: widthBounds[keyPath: bound],
                        longWidth: widthBounds[keyPath: bound]))
            }
            let limits = corners.map { corner in (0...fits.count).flatMap { _ in corner } }
            let origin = start
            let result = LeastSquares(
                lower: limits[0], upper: limits[1],
                residuals: { p in
                    let bands = Self.bands(p)
                    return misses(bands, curve) + zip(p, origin).map { startPull * ($0 - $1) }
                }
            ).minimize(from: start)
            residuals = misses(bands(result.parameters), curve)
            fits.append(
                SlideDyeFit(
                    dye: dye, bands: bands(result.parameters).sorted { $0.center < $1.center }, rms: residuals.rms,
                    maxAbs: residuals.maxAbs, termination: result.termination))
            start = result.parameters
        }
        return fits
    }

    private static func misses(_ bands: [Band], _ curve: DigitizedCurve) -> [Double] {
        zip(curve.x, curve.y).map { x, y in y - bands.reduce(0) { $0 + $1.density(at: x) } }
    }

    /// Wavelengths in `startingWidth`s, so the solver sees every parameter near the same size.
    private static func parameters(_ band: Band) -> [Double] {
        [band.center / startingWidth, band.height, band.shortWidth / startingWidth, band.longWidth / startingWidth]
    }

    private static func bands(_ p: [Double]) -> [Band] {
        stride(from: 0, to: p.count, by: 4).map {
            Band(
                center: p[$0] * startingWidth, height: p[$0 + 1], shortWidth: p[$0 + 2] * startingWidth,
                longWidth: p[$0 + 3] * startingWidth)
        }
    }
}

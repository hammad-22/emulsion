import EmulsionCore
import Foundation

/// The engine's negative curve run backwards, fitted to one slide dye's amounts (docs/CONSTANTS.md, "SlideFilmReport").
struct SlideCurveFit: Codable, Sendable, Equatable {
    /// The lightest traced density isn't quite the curve's own floor.
    static let offsetBounds = NegativeCurveForm.offsetBounds
    /// Per log10 exposure; wide margins around slide gradients (about 1.5–3).
    static let gammaBounds = 0.5...6.0
    static let widthBounds = 0.02...1.5
    /// How far past the traced exposures either bend may lie, log10.
    static let bendMargin = 1.0

    let dye: NegativeDyeSet.Dye
    let offset: Double
    let gamma: Double
    /// Where the straight line reaches clear film, log10 exposure relative to mid-gray.
    let highlightExposure: Double
    let highlightWidth: Double
    /// Where the straight line reaches maximum density.
    let shadowExposure: Double
    let shadowWidth: Double
    /// Measured minus fitted dye amount.
    let rms: Double
    let maxAbs: Double
    let anyParameterAtBound: Bool
    let termination: LeastSquares.Termination

    /// Dye amount in unexposed film, offset left out.
    var maximumAmount: Double { gamma * (highlightExposure - shadowExposure) }

    func amount(at logExposure: Double) -> Double {
        Self.amount([offset, gamma, highlightExposure, highlightWidth, shadowExposure, shadowWidth], at: logExposure)
    }

    private static func amount(_ p: [Double], at x: Double) -> Double {
        p[0]
            + FilmModel.slideDyeAmount(
                logExposure: x, gamma: p[1], highlightExposure: p[2], highlightWidth: p[3], shadowExposure: p[4], shadowWidth: p[5])
    }

    /// nil when the samples in the middle third are too few to start from, or don't fall with exposure.
    static func fitting(_ dye: NegativeDyeSet.Dye, _ curve: DigitizedCurve) -> SlideCurveFit? {
        guard let line = NegativeFit.straightLine(curve), line.slope < 0, let first = curve.x.first, let last = curve.x.last,
            let highest = curve.y.max()
        else { return nil }
        let gamma = -line.slope
        let highlight = line.intercept / gamma
        // The curve passes gamma·width·ln 2 above its floor at the bend.
        let width = curve.value(at: highlight, edge: .hold) / (gamma * M_LN2)
        let bends = (first - bendMargin)...(last + bendMargin)
        let bounds = [offsetBounds, gammaBounds, bends, widthBounds, bends, widthBounds]
        let result = LeastSquares(
            lower: bounds.map(\.lowerBound), upper: bounds.map(\.upperBound),
            residuals: { p in zip(curve.x, curve.y).map { $1 - amount(p, at: $0) } }
        ).minimize(from: [0, gamma, highlight, width, highlight - highest / gamma, width])
        let p = result.parameters
        return SlideCurveFit(
            dye: dye, offset: p[0], gamma: p[1], highlightExposure: p[2], highlightWidth: p[3], shadowExposure: p[4], shadowWidth: p[5],
            rms: result.residuals.rms, maxAbs: result.residuals.maxAbs, anyParameterAtBound: result.atBound.contains(true),
            termination: result.termination)
    }
}

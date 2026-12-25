import Foundation

/// The engine's print curve (`FilmModel.printDensity`) without its base, fitted to one dye's amounts.
struct PaperCurveFit: Codable, Sendable, Equatable {
    /// Per log10 exposure; wide margins around paper gradients (reflection 3–4, single pass under half that).
    static let gammaBounds = 0.2...10.0
    static let rangeBounds = 0.2...6.0
    static let shapeBounds = 0.05...5.0
    /// How far past the traced exposures the center may lie, log10.
    static let centerMargin = 1.0

    let dye: NegativeDyeSet.Dye
    let gamma: Double
    let range: Double
    let center: Double
    /// 1 is a symmetric logistic.
    let shape: Double
    /// Measured minus fitted dye amount.
    let rms: Double
    let maxAbs: Double
    let anyParameterAtBound: Bool
    let termination: LeastSquares.Termination

    func amount(at logExposure: Double) -> Double {
        Self.amount([gamma, range, center, shape], at: logExposure)
    }

    private static func amount(_ p: [Double], at x: Double) -> Double {
        p[1] * pow(1 + exp(-4 * p[0] / p[1] * (x - p[2])), -1 / p[3])
    }

    /// nil when too few samples lie in the middle third to start from.
    static func fitting(_ dye: NegativeDyeSet.Dye, _ curve: DigitizedCurve) -> PaperCurveFit? {
        guard let line = NegativeFit.straightLine(curve), line.slope > 0, let first = curve.x.first, let last = curve.x.last,
            let highest = curve.y.max()
        else { return nil }
        let bounds = [gammaBounds, rangeBounds, (first - centerMargin)...(last + centerMargin), shapeBounds]
        let result = LeastSquares(
            lower: bounds.map(\.lowerBound), upper: bounds.map(\.upperBound),
            residuals: { p in zip(curve.x, curve.y).map { $1 - amount(p, at: $0) } }
        ).minimize(from: [line.slope, highest, (highest / 2 - line.intercept) / line.slope, 1])
        let p = result.parameters
        return PaperCurveFit(
            dye: dye, gamma: p[0], range: p[1], center: p[2], shape: p[3], rms: result.residuals.rms, maxAbs: result.residuals.maxAbs,
            anyParameterAtBound: result.atBound.contains(true), termination: result.termination)
    }
}

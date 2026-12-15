import Foundation

/// Blackbody spectral power from Planck's law, relative to 1 at 560 nm (pure physics, zero copyright).
enum PlanckianIlluminant {
    /// c₂ = hc / k_B in nm·K (CODATA 2018, exact SI).
    private static let secondRadiationConstantNanometerKelvin = 1.438776877e7
    static let referenceNanometers = 560.0

    static let candleCCT = 1900.0
    static let warmTungstenCCT = 2700.0
    static let cieACCT = 2856.0
    static let tungstenCCT = cieACCT
    static let studioTungstenCCT = 3200.0
    static let daylightCCT = 6504.0

    static func relativePower(nanometers lambda: Double, kelvin: Double) -> Double {
        precondition(lambda > 0 && lambda.isFinite, "wavelength must be positive and finite")
        precondition(kelvin > 0 && kelvin.isFinite, "kelvin must be positive and finite")
        let exponent = secondRadiationConstantNanometerKelvin / (lambda * kelvin)
        let referenceExponent = secondRadiationConstantNanometerKelvin / (referenceNanometers * kelvin)
        return pow(referenceNanometers / lambda, 5) * expm1(referenceExponent) / expm1(exponent)
    }

    /// Relative spectral power distribution sampled on `grid`, equal to 1.0 at 560 nm.
    static func spectrum(on grid: SpectralGrid, kelvin: Double) -> [Double] {
        grid.wavelengths.map { relativePower(nanometers: $0, kelvin: kelvin) }
    }

    /// Spectral power distribution normalized so the discrete integral ∑ S(λ)·Δλ equals 1.
    static func unitAreaSpectrum(on grid: SpectralGrid, kelvin: Double) -> [Double] {
        let raw = spectrum(on: grid, kelvin: kelvin)
        let area = raw.reduce(0, +) * grid.stepNanometers
        precondition(area > 0 && area.isFinite, "illuminant integral must be positive and finite")
        return raw.map { $0 / area }
    }
}

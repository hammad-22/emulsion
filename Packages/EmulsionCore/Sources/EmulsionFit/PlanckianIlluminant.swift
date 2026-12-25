import Foundation

/// Blackbody spectral power from Planck's law, relative to 1 at 560 nm.
enum PlanckianIlluminant {
    /// c₂ = hc / k_B in nm·K (CODATA 2018, exact SI).
    private static let secondRadiationConstantNanometerKelvin = 1.438776877e7
    static let referenceNanometers = 560.0

    /// Artistic preset: a candle flame is only roughly Planckian.
    static let candleCCT = 1900.0
    static let warmTungstenCCT = 2700.0
    /// CIE standard illuminant A is defined with the 1931 c₂ = 1.435e7 nm·K at 2848 K (CIE 15:2004, ISO 11664-2);
    /// the same c₂/T ratio at today's c₂ reproduces that SPD exactly (≈ 2855.5 K, the nominal "2856 K").
    static let cieAKelvin = 2848.0 * secondRadiationConstantNanometerKelvin / 1.435e7
    static let tungstenCCT = cieAKelvin
    static let studioTungstenCCT = 3200.0
    static let daylightCCT = 6504.0

    static func relativePower(nanometers lambda: Double, kelvin: Double) -> Double {
        precondition(lambda > 0 && lambda.isFinite, "wavelength must be positive and finite")
        precondition(kelvin > 0 && kelvin.isFinite, "kelvin must be positive and finite")
        let exponent = secondRadiationConstantNanometerKelvin / (lambda * kelvin)
        let referenceExponent = secondRadiationConstantNanometerKelvin / (referenceNanometers * kelvin)
        return pow(referenceNanometers / lambda, 5) * expm1(referenceExponent) / expm1(exponent)
    }

    static func spectrum(on grid: SpectralGrid, kelvin: Double) -> [Double] {
        grid.wavelengths.map { relativePower(nanometers: $0, kelvin: kelvin) }
    }
}

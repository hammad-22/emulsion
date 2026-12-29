import Foundation

/// Blackbody spectral power from Planck's law, relative to 1 at 560 nm.
enum PlanckianIlluminant {
    /// c₂ = hc / k_B in nm·K (CODATA 2018, exact SI).
    private static let secondRadiationConstantNanometerKelvin = 1.438776877e7
    /// CIE standard illuminant A is defined with the 1931 c₂ at 2848 K (CIE 15:2004, ISO 11664-2).
    private static let cieASecondRadiationConstantNanometerKelvin = 1.435e7
    private static let cieADefiningKelvin = 2848.0
    private static let referenceNanometers = 560.0

    /// Artistic preset: a candle flame is only roughly Planckian.
    static let candleCCT = 1900.0
    static let warmTungstenCCT = 2700.0
    /// The same c₂/T ratio as CIE A's definition at today's c₂ (≈ 2855.5 K, the nominal "2856 K"), so the SPD is CIE A's.
    static let cieAKelvin = cieADefiningKelvin * secondRadiationConstantNanometerKelvin / cieASecondRadiationConstantNanometerKelvin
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

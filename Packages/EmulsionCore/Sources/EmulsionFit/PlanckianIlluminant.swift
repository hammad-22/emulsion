import Foundation

/// Blackbody spectral power from Planck's law, relative to 1 at 560 nm.
enum PlanckianIlluminant {
    /// c₂ = hc / k_B in nm·K (CODATA 2018, exact SI).
    private static let secondRadiationConstantNanometerKelvin = 1.438776877e7
    private static let referenceNanometers = 560.0

    static let daylightCCT = 6504.0
    static let tungstenCCT = 2856.0

    static func relativePower(nanometers lambda: Double, kelvin: Double) -> Double {
        let exponent = secondRadiationConstantNanometerKelvin / (lambda * kelvin)
        let referenceExponent = secondRadiationConstantNanometerKelvin / (referenceNanometers * kelvin)
        return pow(referenceNanometers / lambda, 5) * expm1(referenceExponent) / expm1(exponent)
    }
}

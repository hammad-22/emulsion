import simd

/// A linear RGB color as a smooth reflectance in [0, 1], times `luminanceScale` for HDR light (max channel > 1).
///
/// No three-channel upsampler can recover narrow-band emitters (LED, neon, sodium, fluorescent);
/// those need an explicit illuminant spectrum.
struct UpsampledSpectrum: Sendable {
    let reflectance: [Double]
    /// Fitted polynomial coefficients (Jakob–Hanika) or Lagrange multipliers (Peters MESE), not raw Fourier moments.
    let coefficients: SIMD3<Double>
    let luminanceScale: Double
    let iterations: Int
    /// Whether the round-trip RGB error met the solver's convergence threshold (false on boundary-clipped targets).
    let converged: Bool
    /// Round-trip RGB error (relative to the input peak for HDR inputs with max channel > 1).
    let roundTripRGBError: Double
    let roundTripDeltaE76: Double

    /// RMS of adjacent-sample steps; lower is smoother.
    var roughness: Double { zip(reflectance.dropFirst(), reflectance).map(-).rms }
}

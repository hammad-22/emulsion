/// A linear RGB color as a smooth reflectance in [0, 1], times `luminanceScale` for HDR light (max channel > 1).
///
/// No three-channel upsampler can recover narrow-band emitters (LED, neon, sodium, fluorescent);
/// those need an explicit illuminant spectrum.
struct UpsampledSpectrum: Sendable {
    let reflectance: [Double]
    let luminanceScale: Double
    let iterations: Int
    let roundTripRGBError: Double
    let roundTripDeltaE76: Double

    /// RMS of adjacent-sample steps; lower is smoother.
    var roughness: Double { zip(reflectance.dropFirst(), reflectance).map(-).rms }
}

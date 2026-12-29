import CoreImage
import simd

/// The film process split at the negative; Swift mirror of the kernels `negativeToCineon` and `cineonToPrint`.
extension FilmModel {
    /// `logExposure` lowered by the same amount in every layer until the negative's density fits under `density`.
    /// Clipping each channel by itself would tint bright neutral light, because green is the densest.
    func exposure(_ logExposure: SIMD3<Double>, within density: Double) -> SIMD3<Double> {
        guard negativePrintingDensity(logExposure).max() > density else { return logExposure }
        var (lo, hi) = (0.0, Self.maximumLogExposure)
        for _ in 0..<50 {
            let mid = (lo + hi) / 2
            if negativePrintingDensity(logExposure - mid).max() > density { lo = mid } else { hi = mid }
        }
        return logExposure - hi
    }

    /// The print of a negative of printing density `density` above its minimum, before the gamut fit. Highlight chroma
    /// retention sees the light recovered from the density, so where a layer's exposure was clamped (light outside the
    /// layers' gamut) or lowered by halation it differs slightly from `render`.
    func print(density: SIMD3<Double>) -> SIMD3<Double> {
        let logExposure = layerLogExposure(dyeAmount: printingDensity.inverse * density)
        let exposure = SIMD3((0..<3).map { 0.18 * pow(10, logExposure[$0]) })
        return viewed(retained(printed(density: density, lights: .zero), light: inverseSensitivity * exposure, lights: .zero))
    }

    /// The inverse of `negativeDyeAmount`, by bisection over the exposures the engine reaches; amounts the curve
    /// can't reach give the end of that range. The kernel takes 24 steps (7e-7, float precision).
    func layerLogExposure(dyeAmount: SIMD3<Double>) -> SIMD3<Double> {
        var lo = SIMD3(repeating: Self.minimumLogExposure)
        var hi = SIMD3(repeating: Self.maximumLogExposure)
        for _ in 0..<50 {
            let mid = (lo + hi) / 2
            let below = negativeDyeAmount(mid) .< dyeAmount
            lo.replace(with: mid, where: below)
            hi.replace(with: mid, where: .!below)
        }
        return (lo + hi) / 2
    }

    /// The arguments `cineonToPrint` takes after `kernelArguments`.
    var cineonToPrintArguments: [CIVector] {
        inverseSensitivityRows + CIVector.rows(of: printingDensity.inverse) + [CineonLog.kernelArgument]
    }
}

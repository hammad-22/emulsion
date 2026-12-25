import CoreImage
import simd

/// Cineon 10-bit log: printing density above the negative's minimum density as code values (sources in
/// docs/CONSTANTS.md, "CineonLog").
enum CineonLog {
    static let maximumCode = 1023.0
    /// The code of minimum density (unexposed, processed film).
    static let baseCode = 95.0
    static let densityPerCode = 0.002

    /// The density of code 1023.
    static let maximumDensity = (maximumCode - baseCode) * densityPerCode

    /// The 10-bit code for `density` above minimum density, unrounded.
    static func code(density: SIMD3<Double>) -> SIMD3<Double> {
        simd_clamp(baseCode + density / densityPerCode, .zero, SIMD3(repeating: maximumCode))
    }

    static func density(code: SIMD3<Double>) -> SIMD3<Double> { (code - baseCode) * densityPerCode }

    /// The kernels' `encoding`: the signal (code / 1023) of minimum density and per unit density.
    static var kernelArgument: CIVector { CIVector(x: baseCode / maximumCode, y: 1 / (densityPerCode * maximumCode), z: 0, w: 0) }
}

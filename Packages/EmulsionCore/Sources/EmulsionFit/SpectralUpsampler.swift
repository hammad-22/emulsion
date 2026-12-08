import Foundation
import simd

/// Published smooth reflectance upsampling methods compared in `EmulsionFit` (MOV-205).
enum SpectralUpsamplingMethod: String, CaseIterable, Codable, Sendable {
    /// Jakob & Hanika (2019), "A Low-Dimensional Function Space for Efficient Spectral Upsampling" (CGF 38(2)).
    case jakobHanika = "jakob-hanika-2019"
    /// Peters et al. (2019), "Using Moments to Represent Bounded Signals for Spectral Rendering" (ACM TOG 38(4)).
    case petersMese = "peters-mese-2019"
}

/// Result of upsampling a linear RGB color into a bounded reflectance spectrum and optional HDR scale.
///
/// Reflectance upsamplers produce smooth spectra in `[0, 1]`. For HDR scene light (`max(r, g, b) > 1`),
/// the positive scalar `luminanceScale` is factored out so the reflectance stays strictly in `[0, 1]`;
/// effective radiance is `luminanceScale * reflectance(lambda) * illuminant(lambda)`.
/// Note: no 3-channel RGB upsampler can reconstruct narrow-band emitter spikes (LED, neon, sodium,
/// fluorescent); those require explicit illuminant SPDs.
struct UpsampledSpectrum: Equatable, Sendable {
    let method: SpectralUpsamplingMethod
    let reflectance: [Double]
    let luminanceScale: Double
    let coefficients: SIMD3<Double>
    let iterations: Int
    let roundTripRGBError: Double
    let roundTripDeltaE76: Double

    /// First-difference roughness: RMS of adjacent 5 nm reflectance steps (lower is smoother).
    var roughness: Double {
        guard reflectance.count > 1 else { return 0 }
        var sumSquares = 0.0
        for i in 1..<reflectance.count {
            let diff = reflectance[i] - reflectance[i - 1]
            sumSquares += diff * diff
        }
        return (sumSquares / Double(reflectance.count - 1)).squareRoot()
    }
}

/// Shared clean-room solver infrastructure for 3-parameter bounded reflectance models.
enum SpectralUpsamplerSolver {
    static let maxIterations = 80
    static let xyzConvergenceTolerance = 1e-10
    static let initialDamping = 1e-6
    static let maxDamping = 1e6
    static let minReflectanceFloor = 1e-5
    static let maxReflectanceCeiling = 1.0 - 1e-5

    /// Factors HDR RGB (`max > 1`) into a `[0, 1]` reflectance RGB and a scalar luminance multiplier.
    /// Non-finite or negative components are sanitized to 0 so the solver always sees finite non-negative light.
    static func factorHDR(_ rgb: SIMD3<Double>) -> (normalized: SIMD3<Double>, scale: Double, sanitized: SIMD3<Double>) {
        func clean(_ v: Double) -> Double { v.isFinite ? max(0, v) : 0 }
        let sanitized = SIMD3(clean(rgb.x), clean(rgb.y), clean(rgb.z))
        let peak = max(sanitized.x, max(sanitized.y, sanitized.z))
        if peak > 1 {
            return (sanitized / peak, peak, sanitized)
        }
        return (sanitized, 1, sanitized)
    }

    /// Damped Gauss-Newton / Levenberg-Marquardt solver matching 3 spectral parameters to a target XYZ.
    static func fit(
        targetRGB: SIMD3<Double>,
        gamut: SpectralGamut,
        context: SpectralContext,
        method: SpectralUpsamplingMethod,
        initialCoefficients: (Double) -> SIMD3<Double>,
        evaluate: (SIMD3<Double>, Int) -> (value: Double, gradient: SIMD3<Double>)
    ) -> UpsampledSpectrum {
        let (normalizedRGB, scale, sanitizedInput) = factorHDR(targetRGB)
        let targetXYZ = context.xyz(fromRGB: normalizedRGB, gamut: gamut)
        let initialY = min(maxReflectanceCeiling, max(minReflectanceFloor, targetXYZ.y))
        var coeffs = initialCoefficients(initialY)

        let count = context.grid.count
        var damping = initialDamping
        var bestError = Double.infinity
        var iterations = 0

        func evalResidualAndJacobian(_ c: SIMD3<Double>) -> (xyz: SIMD3<Double>, jacobian: [Double]) {
            var xyz = SIMD3<Double>.zero
            var j = [Double](repeating: 0, count: 9)
            for i in 0..<count {
                let w = context.weights[i]
                let (r, grad) = evaluate(c, i)
                xyz += w * r
                j[0] += w.x * grad.x
                j[1] += w.x * grad.y
                j[2] += w.x * grad.z
                j[3] += w.y * grad.x
                j[4] += w.y * grad.y
                j[5] += w.y * grad.z
                j[6] += w.z * grad.x
                j[7] += w.z * grad.y
                j[8] += w.z * grad.z
            }
            return (xyz, j)
        }

        for iter in 1...maxIterations {
            iterations = iter
            let (currentXYZ, j) = evalResidualAndJacobian(coeffs)
            let residual = targetXYZ - currentXYZ
            let err2 = simd_length_squared(residual)
            bestError = err2
            if err2 <= xyzConvergenceTolerance * xyzConvergenceTolerance { break }

            // Form normal equations (J^T J + damping * I) * step = J^T * residual.
            var jtj = [Double](repeating: 0, count: 9)
            var jtr = [Double](repeating: 0, count: 3)
            let resArr = [residual.x, residual.y, residual.z]
            for row in 0..<3 {
                for a in 0..<3 {
                    jtr[a] += j[row * 3 + a] * resArr[row]
                    for b in 0..<3 {
                        jtj[a * 3 + b] += j[row * 3 + a] * j[row * 3 + b]
                    }
                }
            }

            var accepted = false
            while damping <= maxDamping {
                var damped = jtj
                for k in 0..<3 { damped[k * 3 + k] += damping }
                if let step = NormalEquations.solve(damped, jtr) {
                    let candidate = coeffs + SIMD3(step[0], step[1], step[2])
                    if candidate.x.isFinite, candidate.y.isFinite, candidate.z.isFinite {
                        var candXYZ = SIMD3<Double>.zero
                        for i in 0..<count { candXYZ += context.weights[i] * evaluate(candidate, i).value }
                        let candErr2 = simd_length_squared(targetXYZ - candXYZ)
                        if candErr2 < bestError {
                            coeffs = candidate
                            damping = max(1e-12, damping * 0.25)
                            accepted = true
                            break
                        }
                    }
                }
                damping *= 10
            }
            if !accepted { break }
        }

        let reflectance = (0..<count).map { evaluate(coeffs, $0).value }
        let reconstructedXYZ = context.integrate(reflectance: reflectance)
        let reconstructedRGB = gamut.rgbToXYZ(whitePoint: context.whitePoint).inverse * reconstructedXYZ
        let scaledReconstructedRGB = reconstructedRGB * scale
        let rgbError = simd_length(scaledReconstructedRGB - sanitizedInput) / max(1, scale)
        let deltaE = context.deltaE76(reconstructedXYZ, targetXYZ)

        return UpsampledSpectrum(
            method: method,
            reflectance: reflectance,
            luminanceScale: scale,
            coefficients: coeffs,
            iterations: iterations,
            roundTripRGBError: rgbError,
            roundTripDeltaE76: deltaE
        )
    }
}

import Foundation
import simd

/// Published smooth-reflectance models: R(λ) = f(c · b(λ)), three fitted coefficients c over a fixed basis b.
enum SpectralUpsamplingMethod: String, CaseIterable, Codable, Sendable {
    /// Jakob & Hanika 2019 (CGF 38(2)): sigmoid of a quadratic in normalized wavelength u ∈ [-1, 1],
    /// fitted by minimizing CIE76 ΔE (Eq. 1).
    case jakobHanika = "jakob-hanika-2019"
    /// Peters et al. 2019 (ACM TOG 38(4)), mirrored m = 2 bounded MESE: atan of Lagrange multipliers
    /// over (1, cos φ, cos 2φ) with φ ∈ [0, π] (non-periodic, avoiding Fig. 7a endpoint wraparound).
    case petersMese = "peters-mese-2019"
}

/// Fits a method's three coefficients so the reflectance reproduces a target color.
struct SpectralUpsampler: Sendable {
    /// Damped Gauss–Newton with an analytic 3×3 Jacobian; `LeastSquares` needs finite bounds, and these coefficients have none.
    private static let iterationLimit = 80
    private static let xyzTolerance = 1e-10
    private static let labTolerance = 1e-8
    /// Threshold below which a target is considered converged (also triggers continuation / HDR headroom).
    static let convergenceRGBTolerance = 1e-4
    private static let initialDamping = 1e-6
    private static let dampingLimit = 1e6
    private static let dampingFloor = 1e-12
    private static let dampingShrink = 0.25
    private static let dampingGrowth = 10.0
    /// Keeps the first guess finite for a black or white target.
    private static let reflectanceMargin = 1e-5
    private static let continuationPeakCeiling = 0.5
    private static let hdrHeadroomFactors: [Double] = [1, 2, 4, 8, 16]

    let method: SpectralUpsamplingMethod
    let context: SpectralContext
    private let basis: [SIMD3<Double>]

    init(method: SpectralUpsamplingMethod, context: SpectralContext = SpectralContext()) {
        self.method = method
        self.context = context
        basis = context.grid.normalizedCoordinates.map { u in
            switch method {
            case .jakobHanika:
                return SIMD3(1, u, u * u)
            case .petersMese:
                // Mirrored m = 2 half-period mapping φ ∈ [0, π] so 380 nm and 780 nm are independent.
                let phi = 0.5 * .pi * (u + 1)
                return SIMD3(1, cos(phi), cos(2 * phi))
            }
        }
    }

    func upsample(rgb: SIMD3<Double>, gamut: SpectralGamut) -> UpsampledSpectrum {
        let light = Self.sanitize(rgb)
        let peak = light.max()

        if peak <= 1 {
            let fit = solveWithContinuation(targetRGB: light, gamut: gamut)
            return UpsampledSpectrum(
                reflectance: fit.reflectance,
                coefficients: fit.coefficients,
                luminanceScale: 1,
                iterations: fit.iterations,
                converged: fit.rgbError <= Self.convergenceRGBTolerance,
                roundTripRGBError: fit.rgbError,
                roundTripDeltaE76: fit.deltaE76
            )
        }

        // For HDR light (peak > 1), allow extra headroom if peak-normalizing puts a saturated color
        // outside the [0, 1] reflectance solid (e.g. Display P3 (2, 0.1, 0.1) at scale 2 vs 4).
        var best: (fit: FitResult, headroom: Double, relativeRGBError: Double)?
        for headroom in Self.hdrHeadroomFactors {
            let scaledTarget = (light / peak) / headroom
            let fit = solveWithContinuation(targetRGB: scaledTarget, gamut: gamut)
            let relativeRGBError = fit.rgbError * headroom
            if best == nil || relativeRGBError < best!.relativeRGBError {
                best = (fit, headroom, relativeRGBError)
            }
            if relativeRGBError <= Self.convergenceRGBTolerance { break }
        }

        let chosen = best!
        return UpsampledSpectrum(
            reflectance: chosen.fit.reflectance,
            coefficients: chosen.fit.coefficients,
            luminanceScale: peak * chosen.headroom,
            iterations: chosen.fit.iterations,
            converged: chosen.relativeRGBError <= Self.convergenceRGBTolerance,
            roundTripRGBError: chosen.relativeRGBError,
            roundTripDeltaE76: chosen.fit.deltaE76
        )
    }

    private struct FitResult {
        let coefficients: SIMD3<Double>
        let reflectance: [Double]
        let iterations: Int
        let rgbError: Double
        let deltaE76: Double
    }

    /// Solves from a neutral guess, falling back to Jakob–Hanika §3.1 brightness continuation for dark saturated targets.
    private func solveWithContinuation(targetRGB: SIMD3<Double>, gamut: SpectralGamut) -> FitResult {
        let direct = solve(targetRGB: targetRGB, gamut: gamut, initialCoefficients: nil)
        let peak = targetRGB.max()
        guard direct.rgbError > Self.convergenceRGBTolerance, peak > 0, peak < Self.continuationPeakCeiling else {
            return direct
        }

        // Build a geometric brightness ladder from ~0.5 peak down to the target brightness.
        var multipliers: [Double] = []
        var factor = Self.continuationPeakCeiling / peak
        while factor > 1.5 {
            multipliers.append(factor)
            factor *= 0.5
        }
        multipliers.append(1.0)

        var warmStart: SIMD3<Double>?
        var totalIterations = direct.iterations
        var lastFit = direct
        for multiplier in multipliers {
            let stepTarget = targetRGB * multiplier
            let stepFit = solve(targetRGB: stepTarget, gamut: gamut, initialCoefficients: warmStart)
            totalIterations += stepFit.iterations
            warmStart = stepFit.coefficients
            lastFit = stepFit
        }

        if lastFit.rgbError < direct.rgbError {
            return FitResult(
                coefficients: lastFit.coefficients,
                reflectance: lastFit.reflectance,
                iterations: totalIterations,
                rgbError: lastFit.rgbError,
                deltaE76: lastFit.deltaE76
            )
        }
        return direct
    }

    private func solve(targetRGB: SIMD3<Double>, gamut: SpectralGamut, initialCoefficients: SIMD3<Double>?) -> FitResult {
        let targetXYZ = context.xyz(fromRGB: targetRGB, gamut: gamut)
        let targetLab = context.cieLab(fromXYZ: targetXYZ)
        let toleranceSquared: Double =
            switch method {
            case .jakobHanika: Self.labTolerance * Self.labTolerance
            case .petersMese: Self.xyzTolerance * Self.xyzTolerance
            }

        var coefficients: SIMD3<Double>
        if let initialCoefficients {
            coefficients = initialCoefficients
        } else {
            let firstGuess = min(1 - Self.reflectanceMargin, max(Self.reflectanceMargin, targetXYZ.y))
            coefficients = SIMD3(inverseTransform(firstGuess), 0, 0)
        }
        var damping = Self.initialDamping
        var iterations = 0

        for iteration in 1...Self.iterationLimit {
            iterations = iteration
            let (residual, jacobian) = objectiveResidualAndJacobian(
                coefficients: coefficients, targetXYZ: targetXYZ, targetLab: targetLab
            )
            let error = simd_length_squared(residual)
            if error <= toleranceSquared { break }
            let jtj = jacobian.transpose * jacobian
            let jtr = jacobian.transpose * residual

            var accepted = false
            while !accepted, damping <= Self.dampingLimit {
                let candidate = coefficients + (jtj + simd_double3x3(diagonal: SIMD3(repeating: damping))).inverse * jtr
                if [candidate.x, candidate.y, candidate.z].allSatisfy(\.isFinite) {
                    let candidateError = objectiveErrorSquared(
                        coefficients: candidate, targetXYZ: targetXYZ, targetLab: targetLab
                    )
                    if candidateError < error {
                        coefficients = candidate
                        damping = max(Self.dampingFloor, damping * Self.dampingShrink)
                        accepted = true
                        continue
                    }
                }
                damping *= Self.dampingGrowth
            }
            if !accepted { break }
        }

        let spectrum = reflectance(coefficients)
        let xyz = context.integrate(reflectance: spectrum)
        let rgbError = simd_length(context.rgb(fromXYZ: xyz, gamut: gamut) - targetRGB)
        return FitResult(
            coefficients: coefficients,
            reflectance: spectrum,
            iterations: iterations,
            rgbError: rgbError,
            deltaE76: context.deltaE76(xyz, targetXYZ)
        )
    }

    private func objectiveResidualAndJacobian(
        coefficients: SIMD3<Double>,
        targetXYZ: SIMD3<Double>,
        targetLab: SIMD3<Double>
    ) -> (SIMD3<Double>, simd_double3x3) {
        let (xyz, jXYZ) = xyzAndJacobian(coefficients)
        switch method {
        case .jakobHanika:
            let (lab, dLabDXYZ) = context.cieLabAndJacobian(fromXYZ: xyz)
            return (targetLab - lab, dLabDXYZ * jXYZ)
        case .petersMese:
            return (targetXYZ - xyz, jXYZ)
        }
    }

    private func objectiveErrorSquared(
        coefficients: SIMD3<Double>,
        targetXYZ: SIMD3<Double>,
        targetLab: SIMD3<Double>
    ) -> Double {
        let xyz = context.integrate(reflectance: reflectance(coefficients))
        switch method {
        case .jakobHanika:
            return simd_length_squared(targetLab - context.cieLab(fromXYZ: xyz))
        case .petersMese:
            return simd_length_squared(targetXYZ - xyz)
        }
    }

    /// Replaces non-finite or negative channels with 0.
    private static func sanitize(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        func clean(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        return SIMD3(clean(rgb.x), clean(rgb.y), clean(rgb.z))
    }

    private func reflectance(_ coefficients: SIMD3<Double>) -> [Double] {
        basis.map { transform(simd_dot(coefficients, $0)) }
    }

    private func xyzAndJacobian(_ coefficients: SIMD3<Double>) -> (SIMD3<Double>, simd_double3x3) {
        var xyz = SIMD3<Double>.zero
        var jacobian = simd_double3x3()
        for (weight, b) in zip(context.weights, basis) {
            let p = simd_dot(coefficients, b)
            xyz += weight * transform(p)
            let gradient = transformSlope(p) * b
            jacobian += simd_double3x3(columns: (weight * gradient.x, weight * gradient.y, weight * gradient.z))
        }
        return (xyz, jacobian)
    }

    private func transform(_ p: Double) -> Double {
        switch method {
        case .jakobHanika: 0.5 + p / (2 * (1 + p * p).squareRoot())
        case .petersMese: atan(p) / .pi + 0.5
        }
    }

    private func transformSlope(_ p: Double) -> Double {
        let q = 1 + p * p
        return switch method {
        case .jakobHanika: 0.5 / (q * q.squareRoot())
        case .petersMese: 1 / (.pi * q)
        }
    }

    private func inverseTransform(_ y: Double) -> Double {
        switch method {
        case .jakobHanika:
            let s = 2 * y - 1
            return s / (1 - s * s).squareRoot()
        case .petersMese: return tan(.pi * (y - 0.5))
        }
    }
}

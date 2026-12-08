import Foundation
import simd

/// Published smooth-reflectance models: R(λ) = f(c · b(λ)), three coefficients c over a fixed basis b.
enum SpectralUpsamplingMethod: String, CaseIterable, Codable, Sendable {
    /// Jakob & Hanika 2019 (CGF 38(2)): sigmoid of a quadratic in normalized wavelength u.
    case jakobHanika = "jakob-hanika-2019"
    /// Peters et al. 2019 (ACM TOG 38(4)), bounded MESE, 3-moment form: atan of (1, cos πu, sin πu).
    case petersMese = "peters-mese-2019"
}

/// Fits a method's three coefficients so the reflectance reproduces a target color's XYZ.
struct SpectralUpsampler: Sendable {
    /// Damped Gauss–Newton with an analytic 3×3 Jacobian; `LeastSquares` needs finite bounds, and these coefficients have none.
    private static let iterationLimit = 80
    private static let xyzTolerance = 1e-10
    private static let initialDamping = 1e-6
    private static let dampingLimit = 1e6
    private static let dampingFloor = 1e-12
    private static let dampingShrink = 0.25
    private static let dampingGrowth = 10.0
    /// Keeps the first guess finite for a black or white target.
    private static let reflectanceMargin = 1e-5

    let method: SpectralUpsamplingMethod
    let context: SpectralContext
    private let basis: [SIMD3<Double>]

    init(method: SpectralUpsamplingMethod, context: SpectralContext = SpectralContext()) {
        self.method = method
        self.context = context
        basis = context.grid.normalizedCoordinates.map { u in
            switch method {
            case .jakobHanika: SIMD3(1, u, u * u)
            case .petersMese: SIMD3(1, cos(.pi * u), sin(.pi * u))
            }
        }
    }

    func upsample(rgb: SIMD3<Double>, gamut: SpectralGamut) -> UpsampledSpectrum {
        let (targetRGB, scale) = Self.factorLuminance(rgb)
        let targetXYZ = context.xyz(fromRGB: targetRGB, gamut: gamut)
        let firstGuess = min(1 - Self.reflectanceMargin, max(Self.reflectanceMargin, targetXYZ.y))
        var coefficients = SIMD3(inverseTransform(firstGuess), 0, 0)
        var damping = Self.initialDamping
        var iterations = 0

        for iteration in 1...Self.iterationLimit {
            iterations = iteration
            let (xyz, jacobian) = xyzAndJacobian(coefficients)
            let residual = targetXYZ - xyz
            let error = simd_length_squared(residual)
            if error <= Self.xyzTolerance * Self.xyzTolerance { break }
            let jtj = jacobian.transpose * jacobian
            let jtr = jacobian.transpose * residual

            var accepted = false
            while !accepted, damping <= Self.dampingLimit {
                let candidate = coefficients + (jtj + simd_double3x3(diagonal: SIMD3(repeating: damping))).inverse * jtr
                if [candidate.x, candidate.y, candidate.z].allSatisfy(\.isFinite),
                    simd_length_squared(targetXYZ - context.integrate(reflectance: reflectance(candidate))) < error
                {
                    coefficients = candidate
                    damping = max(Self.dampingFloor, damping * Self.dampingShrink)
                    accepted = true
                } else {
                    damping *= Self.dampingGrowth
                }
            }
            if !accepted { break }
        }

        let spectrum = reflectance(coefficients)
        let xyz = context.integrate(reflectance: spectrum)
        return UpsampledSpectrum(
            reflectance: spectrum,
            luminanceScale: scale,
            iterations: iterations,
            roundTripRGBError: simd_length(context.rgb(fromXYZ: xyz, gamut: gamut) - targetRGB),
            roundTripDeltaE76: context.deltaE76(xyz, targetXYZ)
        )
    }

    /// Splits HDR light into a [0, 1] color and its peak; non-finite or negative channels become 0.
    private static func factorLuminance(_ rgb: SIMD3<Double>) -> (rgb: SIMD3<Double>, scale: Double) {
        func clean(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        let light = SIMD3(clean(rgb.x), clean(rgb.y), clean(rgb.z))
        let peak = light.max()
        return peak > 1 ? (light / peak, peak) : (light, 1)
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

import Foundation
import simd

/// Clean-room Peters et al. (2019) Bounded Maximum Entropy Spectral Estimation (MESE) upsampler
/// (ACM TOG / SIGGRAPH 38(4), 3-parameter trigonometric form).
///
/// Reflectance model:
///   R(lambda) = (1 / pi) * atan(a0 + a1 * cos(phi) + a2 * sin(phi)) + 0.5,
/// where phi in [-pi, pi] is the warped wavelength phase. The periodic trigonometric basis
/// represents both single-band (red/green/blue) and dual-end (purple/magenta) reflectances
/// strictly within (0, 1) across the full physical reflectance solid.
struct PetersMeseUpsampler: Sendable {
    let context: SpectralContext
    private let cosPhase: [Double]
    private let sinPhase: [Double]

    init(context: SpectralContext = SpectralContext()) {
        self.context = context
        let phases = (0..<context.grid.count).map { context.grid.phaseAngle(at: $0) }
        self.cosPhase = phases.map(cos)
        self.sinPhase = phases.map(sin)
    }

    static func boundedTransform(_ x: Double) -> Double {
        atan(x) / .pi + 0.5
    }

    static func boundedTransformDerivative(_ x: Double) -> Double {
        1.0 / (.pi * (1 + x * x))
    }

    static func inverseBoundedTransform(_ y: Double) -> Double {
        let clamped = min(1 - 1e-9, max(1e-9, y))
        return tan(.pi * (clamped - 0.5))
    }

    func evaluate(coefficients a: SIMD3<Double>, at index: Int) -> Double {
        Self.boundedTransform(a.x + a.y * cosPhase[index] + a.z * sinPhase[index])
    }

    func upsample(rgb: SIMD3<Double>, gamut: SpectralGamut) -> UpsampledSpectrum {
        SpectralUpsamplerSolver.fit(
            targetRGB: rgb,
            gamut: gamut,
            context: context,
            method: .petersMese,
            initialCoefficients: { y in SIMD3(Self.inverseBoundedTransform(y), 0, 0) },
            evaluate: { a, index in
                let c = cosPhase[index]
                let s = sinPhase[index]
                let p = a.x + a.y * c + a.z * s
                let val = Self.boundedTransform(p)
                let deriv = Self.boundedTransformDerivative(p)
                return (val, SIMD3(deriv, deriv * c, deriv * s))
            }
        )
    }
}

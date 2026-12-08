import Foundation
import simd

/// Clean-room Jakob & Hanika (2019) sigmoid-polynomial spectral upsampler (CGF 38(2)).
///
/// Reflectance model:
///   R(lambda) = 0.5 + p / (2 * sqrt(1 + p^2)),  p = c0 * u^2 + c1 * u + c2,
/// where u in [-1, 1] is the normalized wavelength on the spectral grid.
struct JakobHanikaUpsampler: Sendable {
    let context: SpectralContext
    private let coordinates: [Double]

    init(context: SpectralContext = SpectralContext()) {
        self.context = context
        self.coordinates = (0..<context.grid.count).map { context.grid.normalizedCoordinate(at: $0) }
    }

    static func sigmoid(_ x: Double) -> Double {
        0.5 + x / (2 * (1 + x * x).squareRoot())
    }

    static func sigmoidDerivative(_ x: Double) -> Double {
        let denom = 1 + x * x
        return 0.5 / (denom * denom.squareRoot())
    }

    static func inverseSigmoid(_ y: Double) -> Double {
        let clamped = min(1 - 1e-9, max(1e-9, y))
        let shifted = 2 * clamped - 1
        return shifted / (1 - shifted * shifted).squareRoot()
    }

    func evaluate(coefficients c: SIMD3<Double>, at index: Int) -> Double {
        let u = coordinates[index]
        return Self.sigmoid(c.x * u * u + c.y * u + c.z)
    }

    func upsample(rgb: SIMD3<Double>, gamut: SpectralGamut) -> UpsampledSpectrum {
        SpectralUpsamplerSolver.fit(
            targetRGB: rgb,
            gamut: gamut,
            context: context,
            method: .jakobHanika,
            initialCoefficients: { y in SIMD3(0, 0, Self.inverseSigmoid(y)) },
            evaluate: { c, index in
                let u = coordinates[index]
                let p = c.x * u * u + c.y * u + c.z
                let val = Self.sigmoid(p)
                let deriv = Self.sigmoidDerivative(p)
                return (val, SIMD3(deriv * u * u, deriv * u, deriv))
            }
        )
    }
}

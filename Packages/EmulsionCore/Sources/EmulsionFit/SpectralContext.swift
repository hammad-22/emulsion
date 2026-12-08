import EmulsionCore
import simd

/// Reflectance R(λ) in [0, 1] → CIE XYZ under one illuminant, normalized so a perfect white has Y = 1.
struct SpectralContext: Sendable {
    let grid: SpectralGrid
    let illuminantKelvin: Double
    /// Observer(λ) · illuminant(λ) · Δλ / Y_white.
    let weights: [SIMD3<Double>]
    let whitePoint: SIMD3<Double>

    init(grid: SpectralGrid = .standard, illuminantKelvin: Double = PlanckianIlluminant.daylightCCT) {
        self.grid = grid
        self.illuminantKelvin = illuminantKelvin
        let observer = grid.wavelengths.map(AnalyticObserver.xyz(nanometers:))
        let illuminant = grid.wavelengths.map { PlanckianIlluminant.relativePower(nanometers: $0, kelvin: illuminantKelvin) }
        let whiteY = zip(observer, illuminant).reduce(0.0) { $0 + $1.0.y * $1.1 * grid.stepNanometers }
        let scale = grid.stepNanometers / whiteY
        weights = zip(observer, illuminant).map { $0 * ($1 * scale) }
        whitePoint = weights.reduce(.zero, +)
    }

    func integrate(reflectance: [Double]) -> SIMD3<Double> {
        zip(weights, reflectance).reduce(.zero) { $0 + $1.0 * $1.1 }
    }

    func xyz(fromRGB rgb: SIMD3<Double>, gamut: SpectralGamut) -> SIMD3<Double> {
        gamut.rgbToXYZ(white: whitePoint) * rgb
    }

    func rgb(fromXYZ xyz: SIMD3<Double>, gamut: SpectralGamut) -> SIMD3<Double> {
        gamut.rgbToXYZ(white: whitePoint).inverse * xyz
    }

    func rgb(fromReflectance reflectance: [Double], gamut: SpectralGamut) -> SIMD3<Double> {
        rgb(fromXYZ: integrate(reflectance: reflectance), gamut: gamut)
    }

    /// CIE 1976 L*a*b* relative to this context's white.
    func cieLab(fromXYZ xyz: SIMD3<Double>) -> SIMD3<Double> {
        func f(_ t: Double) -> Double {
            let delta = 6.0 / 29.0
            return t > delta * delta * delta ? cbrt(t) : t / (3 * delta * delta) + 4.0 / 29.0
        }
        let fx = f(max(0, xyz.x / whitePoint.x))
        let fy = f(max(0, xyz.y / whitePoint.y))
        let fz = f(max(0, xyz.z / whitePoint.z))
        return SIMD3(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    func deltaE76(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        simd_length(cieLab(fromXYZ: a) - cieLab(fromXYZ: b))
    }
}

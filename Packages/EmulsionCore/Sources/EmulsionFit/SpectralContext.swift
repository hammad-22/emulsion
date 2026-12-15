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
        cieLabAndJacobian(fromXYZ: xyz).lab
    }

    /// CIE 1976 L*a*b* and its analytic 3×3 Jacobian ∂(L*, a*, b*)/∂(X, Y, Z).
    func cieLabAndJacobian(fromXYZ xyz: SIMD3<Double>) -> (lab: SIMD3<Double>, dLabDXYZ: simd_double3x3) {
        let delta = 6.0 / 29.0
        let threshold = delta * delta * delta
        let linearSlope = 1.0 / (3.0 * delta * delta)
        func fAndSlope(_ t: Double) -> (Double, Double) {
            if t > threshold {
                let root = cbrt(t)
                return (root, 1.0 / (3.0 * root * root))
            }
            return (t * linearSlope + 4.0 / 29.0, linearSlope)
        }
        let (fx, dfx) = fAndSlope(max(0, xyz.x / whitePoint.x))
        let (fy, dfy) = fAndSlope(max(0, xyz.y / whitePoint.y))
        let (fz, dfz) = fAndSlope(max(0, xyz.z / whitePoint.z))
        let lab = SIMD3(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
        let gx = dfx / whitePoint.x
        let gy = dfy / whitePoint.y
        let gz = dfz / whitePoint.z
        // Columns are partial derivatives with respect to X, Y, Z.
        let jacobian = simd_double3x3(
            columns: (
                SIMD3(0, 500 * gx, 0),
                SIMD3(116 * gy, -500 * gy, 200 * gy),
                SIMD3(0, 0, -200 * gz)
            ))
        return (lab, jacobian)
    }

    func deltaE76(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        simd_length(cieLab(fromXYZ: a) - cieLab(fromXYZ: b))
    }
}

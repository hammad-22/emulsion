import Foundation
import simd

/// Uniform visible-spectrum grid (380–780 nm, 5 nm step; 81 samples).
struct SpectralGrid: Equatable, Sendable {
    static let standard = SpectralGrid(startNanometers: 380, endNanometers: 780, stepNanometers: 5)

    let startNanometers: Double
    let endNanometers: Double
    let stepNanometers: Double
    let wavelengths: [Double]

    init(startNanometers: Double, endNanometers: Double, stepNanometers: Double) {
        self.startNanometers = startNanometers
        self.endNanometers = endNanometers
        self.stepNanometers = stepNanometers
        let count = Int(((endNanometers - startNanometers) / stepNanometers).rounded()) + 1
        self.wavelengths = (0..<count).map { startNanometers + Double($0) * stepNanometers }
    }

    var count: Int { wavelengths.count }

    /// Wavelength mapped linearly to [-1, 1] for polynomial conditioning.
    func normalizedCoordinate(at index: Int) -> Double {
        let span = endNanometers - startNanometers
        return 2 * (wavelengths[index] - startNanometers) / span - 1
    }

    /// Wavelength mapped linearly to [-pi, pi] for trigonometric moment models.
    func phaseAngle(at index: Int) -> Double {
        normalizedCoordinate(at: index) * .pi
    }
}

/// Analytic CIE 1931 2-degree color matching functions (Wyman, Sloan & Shirley, JCGT 2013).
/// Pure closed-form piecewise Gaussians: avoids third-party CIE CSV tables (CC BY-SA 4.0).
enum AnalyticObserver {
    static func xyz(nanometers lambda: Double) -> SIMD3<Double> {
        let x1 = (lambda - 442.0) * (lambda < 442.0 ? 0.0624 : 0.0374)
        let x2 = (lambda - 599.8) * (lambda < 599.8 ? 0.0264 : 0.0323)
        let x3 = (lambda - 501.1) * (lambda < 501.1 ? 0.0490 : 0.0382)
        let x = 0.362 * exp(-0.5 * x1 * x1) + 1.056 * exp(-0.5 * x2 * x2) - 0.065 * exp(-0.5 * x3 * x3)

        let y1 = (lambda - 568.8) * (lambda < 568.8 ? 0.0213 : 0.0247)
        let y2 = (lambda - 530.9) * (lambda < 530.9 ? 0.0613 : 0.0322)
        let y = 0.821 * exp(-0.5 * y1 * y1) + 0.286 * exp(-0.5 * y2 * y2)

        let z1 = (lambda - 437.0) * (lambda < 437.0 ? 0.0845 : 0.0278)
        let z2 = (lambda - 459.0) * (lambda < 459.0 ? 0.0385 : 0.0725)
        let z = 1.217 * exp(-0.5 * z1 * z1) + 0.681 * exp(-0.5 * z2 * z2)

        return SIMD3(max(0, x), max(0, y), max(0, z))
    }

    static func sample(on grid: SpectralGrid) -> [SIMD3<Double>] {
        grid.wavelengths.map(xyz(nanometers:))
    }
}

/// Pure-physics Planckian blackbody illuminant (Planck's radiation law, normalized to 1 at 560 nm).
enum PlanckianIlluminant {
    /// Second radiation constant c2 = h*c / k_B in nm*K (CODATA 2018 exact SI).
    private static let secondRadiationConstantNmK = 1.438776877e7
    private static let referenceNanometers = 560.0

    static let daylightCCT = 6504.0
    static let tungstenCCT = 2856.0

    static func relativePower(nanometers lambda: Double, kelvin: Double) -> Double {
        let exponent = secondRadiationConstantNmK / (lambda * kelvin)
        let refExponent = secondRadiationConstantNmK / (referenceNanometers * kelvin)
        let ratio = pow(referenceNanometers / lambda, 5)
        return ratio * expm1(refExponent) / expm1(exponent)
    }

    static func sample(kelvin: Double, on grid: SpectralGrid) -> [Double] {
        grid.wavelengths.map { relativePower(nanometers: $0, kelvin: kelvin) }
    }
}

/// Working RGB gamuts evaluated in spectral upsampling comparisons.
enum SpectralGamut: String, CaseIterable, Codable, Sendable {
    case sRGB
    case displayP3
    case rec2020

    var primaries: (r: SIMD2<Double>, g: SIMD2<Double>, b: SIMD2<Double>) {
        switch self {
        case .sRGB: return ([0.64, 0.33], [0.30, 0.60], [0.15, 0.06])
        case .displayP3: return ([0.680, 0.320], [0.265, 0.690], [0.150, 0.060])
        case .rec2020: return ([0.708, 0.292], [0.170, 0.797], [0.131, 0.046])
        }
    }

    /// RGB -> CIE XYZ matrix calibrated to the exact white point of the spectral integration space.
    func rgbToXYZ(whitePoint: SIMD3<Double>) -> simd_double3x3 {
        func column(_ xy: SIMD2<Double>) -> SIMD3<Double> {
            SIMD3(xy.x / xy.y, 1, (1 - xy.x - xy.y) / xy.y)
        }
        let p = primaries
        let basis = simd_double3x3(columns: (column(p.r), column(p.g), column(p.b)))
        let scales = basis.inverse * whitePoint
        return simd_double3x3(columns: (basis.columns.0 * scales.x, basis.columns.1 * scales.y, basis.columns.2 * scales.z))
    }
}

/// Self-consistent spectral integration context: reflectance R(lambda) in [0, 1] -> CIE XYZ (Y_white = 1).
struct SpectralContext: Sendable {
    let grid: SpectralGrid
    let illuminantKelvin: Double
    let illuminant: [Double]
    /// Integration weights: observer(lambda) * illuminant(lambda) * dLambda / Y_white.
    let weights: [SIMD3<Double>]
    let whitePoint: SIMD3<Double>

    init(grid: SpectralGrid = .standard, illuminantKelvin: Double = PlanckianIlluminant.daylightCCT) {
        self.grid = grid
        self.illuminantKelvin = illuminantKelvin
        let cmf = AnalyticObserver.sample(on: grid)
        let spd = PlanckianIlluminant.sample(kelvin: illuminantKelvin, on: grid)
        self.illuminant = spd
        let yWhite = zip(cmf, spd).reduce(0.0) { $0 + $1.0.y * $1.1 * grid.stepNanometers }
        let scale = grid.stepNanometers / yWhite
        let weighted = zip(cmf, spd).map { $0 * ($1 * scale) }
        self.weights = weighted
        self.whitePoint = weighted.reduce(.zero, +)
    }

    func integrate(reflectance: [Double]) -> SIMD3<Double> {
        var xyz = SIMD3<Double>.zero
        for i in 0..<min(reflectance.count, weights.count) {
            xyz += weights[i] * reflectance[i]
        }
        return xyz
    }

    func rgb(fromReflectance reflectance: [Double], gamut: SpectralGamut) -> SIMD3<Double> {
        gamut.rgbToXYZ(whitePoint: whitePoint).inverse * integrate(reflectance: reflectance)
    }

    func xyz(fromRGB rgb: SIMD3<Double>, gamut: SpectralGamut) -> SIMD3<Double> {
        gamut.rgbToXYZ(whitePoint: whitePoint) * rgb
    }

    /// CIE L*a*b* relative to this context's white point.
    func cieLab(fromXYZ xyz: SIMD3<Double>) -> SIMD3<Double> {
        func f(_ t: Double) -> Double {
            let delta = 6.0 / 29.0
            let threshold = delta * delta * delta
            return t > threshold ? cbrt(t) : t / (3 * delta * delta) + 4.0 / 29.0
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

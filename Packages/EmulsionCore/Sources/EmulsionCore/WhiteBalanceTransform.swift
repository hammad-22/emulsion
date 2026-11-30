import Foundation
import simd

/// The 3×3 that carries working-space light developed at a RAW file's as-shot white balance to the same light developed
/// at another (MOV-158): what moves a highlight energy map, measured as shot, to the develop's white balance. Apple
/// applies white balance in camera space and then a matrix, so in the working space it is no per-channel gain, and
/// `CIRAWFilter` exposes no matrices: it is fitted from the unclipped pixels of two small develops of the file
/// (`WhiteBalanceSample`). Two forms: a diagonal in a cone space (`coneDiagonal`, 3 numbers: a chromatic adaptation),
/// and a free 3×3 (`free`, 9), used only when the samples span enough colour to fix it (`minFreeConditioning`). See
/// docs/ENGINE.md, "Measured clipped highlights".
public struct WhiteBalanceTransform: Sendable, Equatable {
    public enum Form: String, Sendable, Codable { case identity, coneDiagonal, free }

    public let matrix: simd_double3x3
    public let form: Form
    /// RMS relative error |M·x − y| / |y| of the chosen form on held-out samples (every other one: each form is fitted
    /// on the rest).
    public let residual: Double
    /// The held-out residual of each form; 0 for the identity.
    public let coneDiagonalResidual: Double
    public let freeResidual: Double
    /// How much colour the samples span: the smallest over the largest eigenvalue of the second moment of their
    /// directions (x / |x|), 0 for one colour (gray only), up to 1.
    public let conditioning: Double
    public let sampleCount: Int

    public static let identity = WhiteBalanceTransform(
        matrix: matrix_identity_double3x3, form: .identity, residual: 0, coneDiagonalResidual: 0, freeResidual: 0, conditioning: 0,
        sampleCount: 0)

    /// The free 3×3 is chosen at this conditioning or more. Measured on the synthetic DNGs (`MeasuredWhiteBalanceTests`):
    /// the night lamps' ground (a slight tint, little colour) gives 5e-8, the soft lamps' 4e-6, the colour chart 0.012.
    /// On the night lamps the free 3×3 fits the ground as well as the cone diagonal (residual 0.0003) but carries the
    /// warm lamp, a colour the ground doesn't span, 2–4% worse. Between the two, two decades from each: an engineering
    /// choice, unverified on real photos.
    static let minFreeConditioning = 1e-3
    /// Fewer usable samples than this and the fit keeps the identity: nothing to fit.
    static let minSamples = 16

    /// The Bradford cone response (Lam 1985, as `ColorMath.bradford`) of working-space light (linear sRGB, D65):
    /// the cone space of the constrained form.
    static let coneFromWorking = ColorMath.bradfordConeFromXYZ * ColorMath.xyzFromLinearSRGB
    /// CAT16's (Li et al. 2017), for comparison only: on the synthetic DNGs its residual is 3–100 times Bradford's
    /// (`MeasuredWhiteBalanceTests`).
    static let cat16ConeFromWorking = ColorMath.cat16ConeFromXYZ * ColorMath.xyzFromLinearSRGB

    init(
        matrix: simd_double3x3, form: Form, residual: Double, coneDiagonalResidual: Double, freeResidual: Double, conditioning: Double,
        sampleCount: Int
    ) {
        self.matrix = matrix
        self.form = form
        self.residual = residual
        self.coneDiagonalResidual = coneDiagonalResidual
        self.freeResidual = freeResidual
        self.conditioning = conditioning
        self.sampleCount = sampleCount
    }

    /// The transform from `asShot` to `current`, two develops of one file at the same size: the identity when `current`
    /// is the as-shot develop or too few pixels are unclipped in both.
    public init(from asShot: WhiteBalanceSample, to current: WhiteBalanceSample) throws {
        guard asShot.width == current.width, asShot.height == current.height else { throw EmulsionError.renderFailed }
        guard current.whiteBalance != nil, asShot.whiteBalance != current.whiteBalance else {
            self = .identity
            return
        }
        let pairs = WhiteBalanceSample.usablePairs(asShot, current)
        self.init(fittedTo: pairs, cone: Self.coneFromWorking)
    }

    /// Both forms fitted to (as-shot, current) pairs, the free one chosen when the samples span enough colour.
    init(fittedTo pairs: [(x: SIMD3<Double>, y: SIMD3<Double>)], cone: simd_double3x3) {
        guard pairs.count >= Self.minSamples else {
            self = .identity
            return
        }
        let even = stride(from: 0, to: pairs.count, by: 2).map { pairs[$0] }
        let odd = stride(from: 1, to: pairs.count, by: 2).map { pairs[$0] }
        let diagonalResidual = Self.residual(Self.coneDiagonal(even, cone: cone), odd)
        let freeResidual = Self.residual(Self.free(even) ?? Self.coneDiagonal(even, cone: cone), odd)
        let conditioning = Self.conditioning(pairs.map(\.x))
        let usesFree = conditioning >= Self.minFreeConditioning
        let free = usesFree ? Self.free(pairs) : nil
        self.init(
            matrix: free ?? Self.coneDiagonal(pairs, cone: cone), form: free == nil ? .coneDiagonal : .free,
            residual: free == nil ? diagonalResidual : freeResidual, coneDiagonalResidual: diagonalResidual,
            freeResidual: freeResidual, conditioning: conditioning, sampleCount: pairs.count)
    }

    /// Each sample's weight 1/|y|²: the fits minimize relative error, so dark and bright pixels count alike.
    private static func weight(_ y: SIMD3<Double>) -> Double { 1 / max(simd_length_squared(y), 1e-30) }

    /// M = C⁻¹·diag(d)·C, d per cone channel by least squares on (C·y)_k ≈ d_k·(C·x)_k.
    static func coneDiagonal(_ pairs: [(x: SIMD3<Double>, y: SIMD3<Double>)], cone: simd_double3x3) -> simd_double3x3 {
        var (numerator, denominator) = (SIMD3<Double>.zero, SIMD3<Double>.zero)
        for (x, y) in pairs {
            let (cx, cy, w) = (cone * x, cone * y, weight(y))
            numerator += w * cx * cy
            denominator += w * cx * cx
        }
        let d = numerator / simd_max(denominator, SIMD3(repeating: 1e-30))
        return cone.inverse * simd_double3x3(diagonal: d) * cone
    }

    /// The free 3×3 by weighted least squares, M = (Σ w·y·xᵀ)(Σ w·x·xᵀ)⁻¹; nil when the samples don't fix it.
    static func free(_ pairs: [(x: SIMD3<Double>, y: SIMD3<Double>)]) -> simd_double3x3? {
        var (yx, xx) = (simd_double3x3(), simd_double3x3())
        for (x, y) in pairs {
            let w = weight(y)
            yx += w * Self.outer(y, x)
            xx += w * Self.outer(x, x)
        }
        guard abs(xx.determinant) > 1e-30 else { return nil }
        return yx * xx.inverse
    }

    /// RMS of |M·x − y| / |y| over `pairs`.
    static func residual(_ m: simd_double3x3, _ pairs: [(x: SIMD3<Double>, y: SIMD3<Double>)]) -> Double {
        guard !pairs.isEmpty else { return 0 }
        let sum = pairs.reduce(0.0) { $0 + simd_length_squared(m * $1.x - $1.y) * weight($1.y) }
        return (sum / Double(pairs.count)).squareRoot()
    }

    /// The smallest over the largest eigenvalue of the mean of u·uᵀ, u = x / |x|.
    static func conditioning(_ samples: [SIMD3<Double>]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var moment = simd_double3x3()
        for x in samples {
            let u = x / max(simd_length(x), 1e-30)
            moment += outer(u, u)
        }
        let eigenvalues = symmetricEigenvalues(moment * (1 / Double(samples.count)))
        return eigenvalues.max() > 0 ? max(eigenvalues.min(), 0) / eigenvalues.max() : 0
    }

    private static func outer(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> simd_double3x3 {
        simd_double3x3(columns: (a * b.x, a * b.y, a * b.z))
    }

    /// The eigenvalues of a symmetric 3×3, closed form (Smith 1961, "Eigenvalues of a symmetric 3 × 3 matrix").
    static func symmetricEigenvalues(_ a: simd_double3x3) -> SIMD3<Double> {
        let off = a[1][0] * a[1][0] + a[2][0] * a[2][0] + a[2][1] * a[2][1]
        let q = (a[0][0] + a[1][1] + a[2][2]) / 3
        let p = ((pow(a[0][0] - q, 2) + pow(a[1][1] - q, 2) + pow(a[2][2] - q, 2) + 2 * off) / 6).squareRoot()
        guard p > 1e-300 else { return SIMD3(repeating: q) }
        let b = (a - simd_double3x3(diagonal: SIMD3(repeating: q))) * (1 / p)
        let phi = acos(min(max(b.determinant / 2, -1), 1)) / 3
        let largest = q + 2 * p * cos(phi)
        let smallest = q + 2 * p * cos(phi + 2 * Double.pi / 3)
        return SIMD3(largest, 3 * q - largest - smallest, smallest)
    }
}

/// A RAW file developed small at one white balance, for fitting `WhiteBalanceTransform` (`RAWDecoder.whiteBalanceSample`).
public struct WhiteBalanceSample: Sendable {
    /// Working-space light per pixel, top row first.
    let pixels: [SIMD3<Float>]
    let width: Int
    let height: Int
    let clipLevel: Double
    /// Nil: as shot.
    public let whiteBalance: CameraWhiteBalance?

    /// Long edge of the develops: 256 × 192 px give tens of thousands of samples on an ordinary photo.
    public static let longEdge: CGFloat = 256
    /// A pixel is a sample when its brightest channel is under this share of the clip level in both develops: well under
    /// where the clipped weight starts (`Halation.highlightEnergyStartShare`, 0.85), so no rebuilt clipped light is in it.
    static let unclippedShare = 0.5
    /// … and over this share (7 stops under the clip): darker pixels are mostly noise on a phone sensor (unverified).
    static let noiseFloorShare = 1.0 / 128
    /// Pixels within this many of one over `unclippedShare` are left out: the develop's Lanczos downscale spreads a
    /// clipped light into its neighbours.
    static let clippedMargin = 2

    /// The (as-shot, current) pairs of pixels usable in both develops.
    static func usablePairs(_ asShot: WhiteBalanceSample, _ current: WhiteBalanceSample) -> [(x: SIMD3<Double>, y: SIMD3<Double>)] {
        let (width, height) = (asShot.width, asShot.height)
        let near = asShot.nearClipped(or: current)
        var pairs = [(x: SIMD3<Double>, y: SIMD3<Double>)]()
        for i in 0..<width * height where !near[i] {
            let (x, y) = (SIMD3<Double>(asShot.pixels[i]), SIMD3<Double>(current.pixels[i]))
            guard x.max() > noiseFloorShare * asShot.clipLevel, y.max() > noiseFloorShare * current.clipLevel else { continue }
            pairs.append((x, y))
        }
        return pairs
    }

    /// Pixels within `clippedMargin` of one over `unclippedShare` of the clip in this develop or `other`.
    private func nearClipped(or other: WhiteBalanceSample) -> [Bool] {
        var bright = [Bool](repeating: false, count: width * height)
        for i in bright.indices {
            bright[i] =
                Double(pixels[i].max()) >= Self.unclippedShare * clipLevel
                || Double(other.pixels[i].max()) >= Self.unclippedShare * other.clipLevel
        }
        var near = bright
        let margin = Self.clippedMargin
        for y in 0..<height {
            for x in 0..<width where bright[y * width + x] {
                for dy in -margin...margin {
                    for dx in -margin...margin {
                        let (nx, ny) = (x + dx, y + dy)
                        if (0..<width).contains(nx), (0..<height).contains(ny) { near[ny * width + nx] = true }
                    }
                }
            }
        }
        return near
    }
}

import EmulsionCore
import Foundation
import simd

/// Clean-room perceptual color-difference and distribution metrics for unpaired & paired look matching (MOV-209).
///
/// Implements OKLab (Ottosson 2020), OKLab Sliced Wasserstein Distance (Heitz 2021),
/// luminance-quantile L1, CIEDE2000 (Sharma–Wu–Dalal 2005), and ΔE_ITP (ITU-R BT.2124).
enum LookMatchingMetrics {
    /// Display P3 linear RGB → CIE XYZ (D65, Y = 1) using `InputColorSpace.displayP3` primaries.
    private static let xyzFromLinearP3: simd_double3x3 = {
        let p = InputColorSpace.displayP3.primaries
        return ColorMath.rgbToXYZ(p.r, p.g, p.b, white: p.white)
    }()

    private static let d65WhitePoint = ColorMath.xyz(InputColorSpace.displayP3.primaries.white)

    /// Ottosson (2020) OKLab M1 (CIE XYZ D65 → LMS) and M2 (LMS^(1/3) → OKLab).
    private static let oklabM1 = simd_double3x3(rows: [
        SIMD3(0.8189330101, 0.3618667424, -0.1288597137),
        SIMD3(0.0329845436, 0.9293118715, 0.0361456387),
        SIMD3(0.0482003018, 0.2643662691, 0.6338517070),
    ])
    private static let oklabM2 = simd_double3x3(rows: [
        SIMD3(0.2104542553, 0.7936177850, -0.0040720468),
        SIMD3(1.9779984951, -2.4285922050, 0.4505937099),
        SIMD3(0.0259040371, 0.7827717662, -0.8086757660),
    ])

    /// ITU-R BT.2124 / BT.2100 XYZ (D65) → ICtCp LMS matrix (with 4% crosstalk per BT.2124 Annex 1).
    private static let ictcpLMSFromXYZ = simd_double3x3(rows: [
        SIMD3(0.3592832590121217, 0.6976051147779502, -0.0358915932320290),
        SIMD3(-0.1920808463704993, 1.1004767970374321, 0.0753748658519118),
        SIMD3(0.0070797844607479, 0.0748396662186362, 0.8433265453898765),
    ])

    /// ITU-R BT.2100 PQ inverse EOTF constants (ST 2084).
    private static let pqM1 = 2610.0 / 16384.0
    private static let pqM2 = 2523.0 / 32.0
    private static let pqC1 = 3424.0 / 4096.0
    private static let pqC2 = 2413.0 / 128.0
    private static let pqC3 = 2392.0 / 128.0
    private static let sdrReferencePeakNits = 100.0
    private static let pqPeakNits = 10_000.0

    // MARK: - Color spaces

    static func oklab(fromLinearP3 rgb: SIMD3<Double>) -> SIMD3<Double> {
        let xyz = xyzFromLinearP3 * simd_max(rgb, .zero)
        let lms = oklabM1 * xyz
        let lmsPrime = SIMD3(cbrt(lms.x), cbrt(lms.y), cbrt(lms.z))
        return oklabM2 * lmsPrime
    }

    static func cieLab(fromLinearP3 rgb: SIMD3<Double>) -> SIMD3<Double> {
        let xyz = xyzFromLinearP3 * simd_max(rgb, .zero)
        let delta = 6.0 / 29.0
        let threshold = delta * delta * delta
        func f(_ t: Double) -> Double {
            t > threshold ? cbrt(t) : t / (3 * delta * delta) + 4.0 / 29.0
        }
        let fx = f(max(0, xyz.x / d65WhitePoint.x))
        let fy = f(max(0, xyz.y / d65WhitePoint.y))
        let fz = f(max(0, xyz.z / d65WhitePoint.z))
        return SIMD3(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    /// ITU-R BT.2124 ITP coordinates from linear Display P3 (referenced to `peakNits`, default 100 cd/m² SDR white).
    static func itp(fromLinearP3 rgb: SIMD3<Double>, peakNits: Double = sdrReferencePeakNits) -> SIMD3<Double> {
        let xyz = xyzFromLinearP3 * simd_max(rgb, .zero)
        let lms = simd_max(ictcpLMSFromXYZ * xyz, .zero)
        let scale = peakNits / pqPeakNits
        func pqEncode(_ y: Double) -> Double {
            let yn = max(0, y * scale)
            let yp = pow(yn, pqM1)
            return pow((pqC1 + pqC2 * yp) / (1.0 + pqC3 * yp), pqM2)
        }
        let lp = pqEncode(lms.x)
        let mp = pqEncode(lms.y)
        let sp = pqEncode(lms.z)
        let intensity = 0.5 * (lp + mp)
        // ITU-R BT.2100 / BT.2124 PQ ICtCp chroma matrix (not HLG).
        let ct = (6610.0 / 4096.0) * lp - (13613.0 / 4096.0) * mp + (7003.0 / 4096.0) * sp
        let cp = (17933.0 / 4096.0) * lp - (17390.0 / 4096.0) * mp - (543.0 / 4096.0) * sp
        return SIMD3(intensity, 0.5 * ct, cp)
    }

    /// Relative luminance Y (CIE XYZ D65) from linear Display P3.
    static func relativeLuminance(fromLinearP3 rgb: SIMD3<Double>) -> Double {
        (xyzFromLinearP3 * simd_max(rgb, .zero)).y
    }

    /// OKLab → linear Display P3 (inverse of `oklab(fromLinearP3:)`).
    static func linearP3(fromOKLab lab: SIMD3<Double>) -> SIMD3<Double> {
        let lmsPrime = oklabM2.inverse * lab
        let lms = SIMD3(
            lmsPrime.x * lmsPrime.x * lmsPrime.x,
            lmsPrime.y * lmsPrime.y * lmsPrime.y,
            lmsPrime.z * lmsPrime.z * lmsPrime.z
        )
        let xyz = oklabM1.inverse * lms
        return xyzFromLinearP3.inverse * xyz
    }

    /// Swift mirror of `Emulsion.ci.metal` `fitP3`: compresses OKLab chroma above 85% of the Display P3 boundary.
    static func fitP3(_ linearP3: SIMD3<Double>) -> SIMD3<Double> {
        var lab = oklab(fromLinearP3: linearP3)
        lab.x = min(1.0, max(0.0, lab.x))
        let chroma = hypot(lab.y, lab.z)
        if chroma < 1e-6 {
            let gray = lab.x * lab.x * lab.x
            return SIMD3(repeating: gray)
        }
        let axis = SIMD2(lab.y, lab.z) / chroma
        var lo = 0.0
        var hi = 0.5
        for _ in 0..<16 {
            let mid = 0.5 * (lo + hi)
            let p3 = Self.linearP3(fromOKLab: SIMD3(lab.x, axis.x * mid, axis.y * mid))
            if p3.min() >= -1e-5 && p3.max() <= 1.00001 { lo = mid } else { hi = mid }
        }
        let cb = max(lo, 1e-6)
        let d = compressDistance(chroma / cb, threshold: 0.85, limit: 1.35, power: 1.2)
        let compressed = Self.linearP3(fromOKLab: SIMD3(lab.x, axis.x * min(d, 1.0) * cb, axis.y * min(d, 1.0) * cb))
        return simd_clamp(compressed, .zero, SIMD3(repeating: 1.0))
    }

    private static func compressDistance(_ d: Double, threshold: Double, limit: Double, power: Double) -> Double {
        if d < threshold { return d }
        let s = (limit - threshold) / pow(pow((1.0 - threshold) / (limit - threshold), -power) - 1.0, 1.0 / power)
        let n = (d - threshold) / s
        return threshold + s * n / pow(1.0 + pow(n, power), 1.0 / power)
    }

    // MARK: - Paired perceptual differences

    /// ITU-R BT.2124 ΔE_ITP between two linear Display P3 colors.
    static func deltaEITP(linearP3 a: SIMD3<Double>, _ b: SIMD3<Double>, peakNits: Double = sdrReferencePeakNits) -> Double {
        720.0 * simd_length(itp(fromLinearP3: a, peakNits: peakNits) - itp(fromLinearP3: b, peakNits: peakNits))
    }

    /// CIEDE2000 (Sharma, Wu & Dalal 2005) between two CIE L*a*b* colors.
    static func deltaE2000(_ lab1: SIMD3<Double>, _ lab2: SIMD3<Double>) -> Double {
        let c1 = hypot(lab1.y, lab1.z)
        let c2 = hypot(lab2.y, lab2.z)
        let cBar = 0.5 * (c1 + c2)
        let cBar7 = pow(cBar, 7)
        let g = 0.5 * (1.0 - sqrt(cBar7 / (cBar7 + pow(25.0, 7))))

        let a1p = (1.0 + g) * lab1.y
        let a2p = (1.0 + g) * lab2.y
        let c1p = hypot(a1p, lab1.z)
        let c2p = hypot(a2p, lab2.z)

        func hueDegrees(_ b: Double, _ ap: Double) -> Double {
            if b == 0 && ap == 0 { return 0 }
            let deg = atan2(b, ap) * (180.0 / .pi)
            return deg >= 0 ? deg : deg + 360.0
        }
        let h1p = hueDegrees(lab1.z, a1p)
        let h2p = hueDegrees(lab2.z, a2p)

        let dLp = lab2.x - lab1.x
        let dCp = c2p - c1p

        let dhp: Double
        if c1p * c2p == 0 {
            dhp = 0
        } else if abs(h2p - h1p) <= 180 {
            dhp = h2p - h1p
        } else if h2p - h1p > 180 {
            dhp = h2p - h1p - 360
        } else {
            dhp = h2p - h1p + 360
        }
        let dHp = 2.0 * sqrt(c1p * c2p) * sin(dhp * 0.5 * .pi / 180.0)

        let lBarP = 0.5 * (lab1.x + lab2.x)
        let cBarP = 0.5 * (c1p + c2p)
        let hBarP: Double
        if c1p * c2p == 0 {
            hBarP = h1p + h2p
        } else if abs(h1p - h2p) <= 180 {
            hBarP = 0.5 * (h1p + h2p)
        } else if h1p + h2p < 360 {
            hBarP = 0.5 * (h1p + h2p + 360)
        } else {
            hBarP = 0.5 * (h1p + h2p - 360)
        }

        let rad = Double.pi / 180.0
        let t =
            1.0
            - 0.17 * cos((hBarP - 30.0) * rad)
            + 0.24 * cos((2.0 * hBarP) * rad)
            + 0.32 * cos((3.0 * hBarP + 6.0) * rad)
            - 0.20 * cos((4.0 * hBarP - 63.0) * rad)
        let dTheta = 30.0 * exp(-pow((hBarP - 275.0) / 25.0, 2))
        let cBarP7 = pow(cBarP, 7)
        let rC = 2.0 * sqrt(cBarP7 / (cBarP7 + pow(25.0, 7)))
        let lTerm = pow(lBarP - 50.0, 2)
        let sL = 1.0 + (0.015 * lTerm) / sqrt(20.0 + lTerm)
        let sC = 1.0 + 0.045 * cBarP
        let sH = 1.0 + 0.015 * cBarP * t
        let rT = -sin(2.0 * dTheta * rad) * rC

        let lRatio = dLp / sL
        let cRatio = dCp / sC
        let hRatio = dHp / sH
        return sqrt(lRatio * lRatio + cRatio * cRatio + hRatio * hRatio + rT * cRatio * hRatio)
    }

    static func deltaE2000(linearP3 a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        deltaE2000(cieLab(fromLinearP3: a), cieLab(fromLinearP3: b))
    }

    // MARK: - Unpaired distribution metrics

    /// Deterministic OKLab Sliced Wasserstein Distance (Heitz 2021), invariant to pixel order.
    /// Returns `nil` when either distribution is empty or contains non-finite channels.
    static func slicedWassersteinOKLab(
        linearP3 a: [SIMD3<Double>],
        _ b: [SIMD3<Double>],
        sliceCount: Int = 64,
        seed: UInt64 = 0xE11A_2090_57D0_0001
    ) -> Double? {
        precondition(sliceCount > 0, "sliceCount must be positive")
        guard !a.isEmpty, !b.isEmpty, allFinite(a), allFinite(b) else { return nil }

        let labA = a.map(oklab(fromLinearP3:))
        let labB = b.map(oklab(fromLinearP3:))
        var rng = SplitMix64(seed: seed)
        var totalDistance = 0.0

        for _ in 0..<sliceCount {
            let direction = rng.unitVector3D()
            let projA = labA.map { simd_dot($0, direction) }.sorted()
            let projB = labB.map { simd_dot($0, direction) }.sorted()
            totalDistance += wasserstein1D(sortedA: projA, sortedB: projB)
        }
        return totalDistance / Double(sliceCount)
    }

    /// Mean absolute difference across `quantileCount` evenly spaced relative-luminance (CIE Y) quantiles.
    /// Returns `nil` when either distribution is empty or contains non-finite channels.
    static func luminanceQuantileL1(
        linearP3 a: [SIMD3<Double>],
        _ b: [SIMD3<Double>],
        quantileCount: Int = 21
    ) -> Double? {
        precondition(quantileCount >= 2, "quantileCount must be at least 2")
        guard !a.isEmpty, !b.isEmpty, allFinite(a), allFinite(b) else { return nil }

        let lA = a.map(relativeLuminance(fromLinearP3:)).sorted()
        let lB = b.map(relativeLuminance(fromLinearP3:)).sorted()
        var sum = 0.0
        for i in 0..<quantileCount {
            let q = Double(i) / Double(quantileCount - 1)
            sum += abs(quantile(sorted: lA, q: q) - quantile(sorted: lB, q: q))
        }
        return sum / Double(quantileCount)
    }

    private static func allFinite(_ colors: [SIMD3<Double>]) -> Bool {
        colors.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
    }

    /// Exact 1D W1 distance ∫ |F_A(x) - F_B(x)| dx between two sorted empirical distributions (exact for any N, M).
    private static func wasserstein1D(sortedA: [Double], sortedB: [Double]) -> Double {
        let n = sortedA.count
        let m = sortedB.count
        if n == m {
            var sum = 0.0
            for i in 0..<n { sum += abs(sortedA[i] - sortedB[i]) }
            return sum / Double(n)
        }
        let invN = 1.0 / Double(n)
        let invM = 1.0 / Double(m)
        var i = 0
        var j = 0
        var cdfA = 0.0
        var cdfB = 0.0
        var prevX = min(sortedA[0], sortedB[0])
        var area = 0.0
        while i < n || j < m {
            let nextX: Double
            if j == m || (i < n && sortedA[i] <= sortedB[j]) {
                nextX = sortedA[i]
            } else {
                nextX = sortedB[j]
            }
            area += abs(cdfA - cdfB) * (nextX - prevX)
            while i < n && sortedA[i] == nextX {
                cdfA += invN
                i += 1
            }
            while j < m && sortedB[j] == nextX {
                cdfB += invM
                j += 1
            }
            prevX = nextX
        }
        return area
    }

    private static func quantile(sorted: [Double], q: Double) -> Double {
        guard sorted.count > 1 else { return sorted.first ?? 0 }
        let clamped = min(1.0, max(0.0, q))
        let pos = clamped * Double(sorted.count - 1)
        let lo = Int(floor(pos))
        let hi = min(sorted.count - 1, lo + 1)
        let frac = pos - Double(lo)
        return sorted[lo] + frac * (sorted[hi] - sorted[lo])
    }

    /// Deterministic 64-bit PRNG (SplitMix64, Steele et al. 2014) for reproducible SWD slice directions.
    private struct SplitMix64 {
        var state: UInt64
        init(seed: UInt64) { self.state = seed }

        mutating func nextUInt64() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func nextUnitDouble() -> Double {
            Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
        }

        /// Uniform random unit vector on S² via equal-area cylindrical projection.
        mutating func unitVector3D() -> SIMD3<Double> {
            let z = 2.0 * nextUnitDouble() - 1.0
            let theta = 2.0 * .pi * nextUnitDouble()
            let r = sqrt(max(0.0, 1.0 - z * z))
            return SIMD3(r * cos(theta), r * sin(theta), z)
        }
    }
}

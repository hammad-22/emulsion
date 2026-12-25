import EmulsionCore
import Foundation
import simd

/// Perceptual color-difference and distribution metrics for paired and unpaired look matching (MOV-209), written from
/// the primary sources: OKLab (Ottosson 2020), its sliced Wasserstein distance (Heitz et al. 2021), luminance-quantile
/// L1, CIEDE2000 (Sharma, Wu & Dalal 2005) and ΔE_ITP (ITU-R BT.2124).
enum LookMatchingMetrics {
    /// Display P3 linear RGB → CIE XYZ (D65, Y = 1) using `InputColorSpace.displayP3` primaries.
    private static let xyzFromLinearP3: simd_double3x3 = {
        let p = InputColorSpace.displayP3.primaries
        return ColorMath.rgbToXYZ(p.r, p.g, p.b, white: p.white)
    }()
    private static let linearP3FromXYZ = xyzFromLinearP3.inverse
    private static let d65WhitePoint = ColorMath.xyz(InputColorSpace.displayP3.primaries.white)

    /// ITU-R BT.2124 Annex 1 step 1 (BT.2100 Table 7): display-referred linear BT.2100 RGB → LMS.
    private static let ictcpLMSFromBT2100 =
        simd_double3x3(rows: [SIMD3(1688, 2146, 262), SIMD3(683, 2951, 462), SIMD3(99, 309, 3688)]) * (1.0 / 4096)
    /// CIE XYZ → ICtCp LMS: BT.2124 Annex 2 conversion 1 (XYZ → BT.2100 RGB) folded into step 1.
    private static let ictcpLMSFromXYZ: simd_double3x3 = {
        let p = InputColorSpace.hlgRec2020.primaries
        return ictcpLMSFromBT2100 * ColorMath.rgbToXYZ(p.r, p.g, p.b, white: p.white).inverse
    }()

    /// ITU-R BT.2124 Annex 1 step 2: the BT.2100 PQ inverse EOTF (SMPTE ST 2084).
    private static let pqM1 = 2610.0 / 16384.0
    private static let pqM2 = 2523.0 / 4096.0 * 128.0
    private static let pqC1 = 3424.0 / 4096.0
    private static let pqC2 = 2413.0 / 4096.0 * 32.0
    private static let pqC3 = 2392.0 / 4096.0 * 32.0
    private static let pqPeakLuminance = 10_000.0
    /// ΔE_ITP = 1 is a just-noticeable difference in the most sensitive adaptation state (BT.2124 Annex 1).
    private static let itpJustNoticeableScale = 720.0
    /// Luminance of linear 1.0, cd/m²: BT.2035's SDR reference white, which BT.2124 Annex 2 (conversion 5) uses.
    /// Scene-referred values need a nominal display luminance for ΔE_ITP (BT.2124 Annex 3).
    private static let sdrWhiteLuminance = 100.0

    /// Slices and seed of the sliced Wasserstein distance: fixed, so every run draws the same directions.
    static let defaultSliceCount = 64
    static let defaultSliceSeed: UInt64 = 0xE11A_2090_57D0_0001
    /// Luminance quantiles compared: every 5% from 0 to 100%.
    static let defaultQuantileCount = 21

    // MARK: - Color spaces

    /// OKLab from CIE XYZ (D65, Y = 1), for checking against Ottosson's published XYZ examples.
    static func oklab(fromXYZ xyz: SIMD3<Double>) -> SIMD3<Double> {
        OutputGamut.oklab(fromLinearP3: linearP3FromXYZ * xyz)
    }

    static func cieLab(fromLinearP3 rgb: SIMD3<Double>) -> SIMD3<Double> {
        ColorMath.cieLab(fromXYZ: simd_max(xyzFromLinearP3 * rgb, .zero), white: d65WhitePoint)
    }

    /// ITU-R BT.2124 Annex 1 ITP (steps 1–4) from absolute CIE XYZ in cd/m².
    static func itp(fromXYZ xyz: SIMD3<Double>) -> SIMD3<Double> {
        // The PQ curve is defined for non-negative light only.
        let lms = simd_max(ictcpLMSFromXYZ * xyz, .zero)
        func pq(_ luminance: Double) -> Double {
            let y = pow(luminance / pqPeakLuminance, pqM1)
            return pow((pqC1 + pqC2 * y) / (1.0 + pqC3 * y), pqM2)
        }
        let (l, m, s) = (pq(lms.x), pq(lms.y), pq(lms.z))
        let intensity = 0.5 * l + 0.5 * m
        let ct = (6610.0 * l - 13613.0 * m + 7003.0 * s) / 4096.0
        let cp = (17933.0 * l - 17390.0 * m - 543.0 * s) / 4096.0
        return SIMD3(intensity, 0.5 * ct, cp)
    }

    /// ITU-R BT.2124 ITP from linear Display P3, with linear 1.0 at the SDR reference white.
    static func itp(fromLinearP3 rgb: SIMD3<Double>) -> SIMD3<Double> {
        itp(fromXYZ: xyzFromLinearP3 * rgb * sdrWhiteLuminance)
    }

    /// Relative luminance Y (CIE XYZ D65) from linear Display P3.
    static func relativeLuminance(fromLinearP3 rgb: SIMD3<Double>) -> Double {
        (xyzFromLinearP3 * simd_max(rgb, .zero)).y
    }

    // MARK: - Paired perceptual differences

    /// ITU-R BT.2124 Annex 1 step 5: ΔE_ITP between two ITP colors.
    static func deltaEITP(itp a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        itpJustNoticeableScale * simd_length(a - b)
    }

    /// ITU-R BT.2124 ΔE_ITP between two linear Display P3 colors.
    static func deltaEITP(linearP3 a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        deltaEITP(itp: itp(fromLinearP3: a), itp(fromLinearP3: b))
    }

    /// CIEDE2000 between two linear Display P3 colors, in CIELAB relative to the display's D65 white.
    static func deltaE2000(linearP3 a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        ColorMath.deltaE2000(cieLab(fromLinearP3: a), cieLab(fromLinearP3: b))
    }

    // MARK: - Unpaired distribution metrics

    /// Deterministic OKLab sliced Wasserstein distance (Heitz et al. 2021, with W1 per slice), invariant to pixel order.
    /// Returns `nil` when either distribution is empty or contains non-finite channels.
    static func slicedWassersteinOKLab(
        linearP3 a: [SIMD3<Double>],
        _ b: [SIMD3<Double>],
        sliceCount: Int = defaultSliceCount,
        seed: UInt64 = defaultSliceSeed
    ) -> Double? {
        precondition(sliceCount > 0, "sliceCount must be positive")
        guard !a.isEmpty, !b.isEmpty, allFinite(a), allFinite(b) else { return nil }

        let labA = a.map(OutputGamut.oklab(fromLinearP3:))
        let labB = b.map(OutputGamut.oklab(fromLinearP3:))
        var random = SplitMix64(seed: seed)
        var totalDistance = 0.0
        for _ in 0..<sliceCount {
            let direction = unitVector(using: &random)
            let projectedA = labA.map { simd_dot($0, direction) }.sorted()
            let projectedB = labB.map { simd_dot($0, direction) }.sorted()
            totalDistance += wasserstein1D(sortedA: projectedA, sortedB: projectedB)
        }
        return totalDistance / Double(sliceCount)
    }

    /// Mean absolute difference across `quantileCount` evenly spaced relative-luminance (CIE Y) quantiles.
    /// Returns `nil` when either distribution is empty or contains non-finite channels.
    static func luminanceQuantileL1(
        linearP3 a: [SIMD3<Double>],
        _ b: [SIMD3<Double>],
        quantileCount: Int = defaultQuantileCount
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

    /// The 1D W1 distance ∫ |F_A(x) − F_B(x)| dx between two sorted, non-empty empirical distributions, exact for any
    /// sample counts.
    static func wasserstein1D(sortedA: [Double], sortedB: [Double]) -> Double {
        let n = sortedA.count
        let m = sortedB.count
        let stepA = 1.0 / Double(n)
        let stepB = 1.0 / Double(m)
        var (i, j) = (0, 0)
        var (cdfA, cdfB) = (0.0, 0.0)
        var previous = min(sortedA[0], sortedB[0])
        var area = 0.0
        while i < n || j < m {
            let x = j == m || (i < n && sortedA[i] <= sortedB[j]) ? sortedA[i] : sortedB[j]
            area += abs(cdfA - cdfB) * (x - previous)
            while i < n && sortedA[i] == x {
                cdfA += stepA
                i += 1
            }
            while j < m && sortedB[j] == x {
                cdfB += stepB
                j += 1
            }
            previous = x
        }
        return area
    }

    /// Linear-interpolated quantile `q` ∈ [0, 1] of a sorted, non-empty array.
    private static func quantile(sorted: [Double], q: Double) -> Double {
        let position = q * Double(sorted.count - 1)
        let lower = Int(position)
        let upper = min(sorted.count - 1, lower + 1)
        return sorted[lower] + (position - Double(lower)) * (sorted[upper] - sorted[lower])
    }

    /// A uniform direction on the unit sphere (Archimedes: uniform z and azimuth), from 53-bit uniform doubles.
    private static func unitVector(using random: inout SplitMix64) -> SIMD3<Double> {
        func unit() -> Double { Double(random.next() >> 11) * 0x1p-53 }
        let z = 2.0 * unit() - 1.0
        let azimuth = 2.0 * .pi * unit()
        let r = (1.0 - z * z).squareRoot()
        return SIMD3(r * cos(azimuth), r * sin(azimuth), z)
    }
}

import Foundation
import simd

/// Whole-frame tone and color statistics: per-channel histograms, shadow/highlight hue, and saturation by brightness (MOV-175).
public struct ToneColorMetrics: Codable, Sendable, Equatable {
    public static let histogramBins = 16
    public static let brightnessBands = 5
    /// Fine histogram bins (0.25-code resolution) for O(N) constant-memory quantile calculation.
    private static let quantileBins = 1024
    /// Minimum circular-mean resultant length for a well-defined hue direction.
    private static let minimumHueResultant = 1e-6

    public struct ChannelSummary: Codable, Sendable, Equatable {
        public let mean: Double
        public let p05: Double
        public let p50: Double
        public let p95: Double
        /// 16 normalized histogram bins spanning `[0, 255]`, summing to 1.
        public let histogram: [Double]
    }

    public let red: ChannelSummary
    public let green: ChannelSummary
    public let blue: ChannelSummary
    /// Circular mean hue (degrees, 0–360) in shadows (`luma < 64`); nil if no net chromatic shadow hue.
    public let shadowHueDegrees: Double?
    /// Circular mean hue (degrees, 0–360) in highlights (`luma >= 192`); nil if no net chromatic highlight hue.
    public let highlightHueDegrees: Double?
    /// Mean HSV saturation `(max - min) / max` across 5 equal luma bands spanning `[0, 256)` (`51.2` codes each).
    public let saturationByBrightness: [Double]
    /// Overall mean HSV saturation.
    public let meanSaturation: Double

    public static func measure(_ frame: MeasuredFrame) -> ToneColorMetrics {
        let count = frame.codes.count
        let invCount = 1.0 / Double(max(1, count))
        var rBins = [Int](repeating: 0, count: quantileBins)
        var gBins = [Int](repeating: 0, count: quantileBins)
        var bBins = [Int](repeating: 0, count: quantileBins)
        var rSum = 0.0
        var gSum = 0.0
        var bSum = 0.0

        var shadowSin = 0.0
        var shadowCos = 0.0
        var shadowCount = 0
        var highSin = 0.0
        var highCos = 0.0
        var highCount = 0
        var satSums = [Double](repeating: 0, count: brightnessBands)
        var satCounts = [Int](repeating: 0, count: brightnessBands)
        var totalSat = 0.0

        let fineScale = Double(quantileBins - 1) / 255.0
        for c in frame.codes {
            let rx = min(255.0, max(0.0, c.x))
            let gy = min(255.0, max(0.0, c.y))
            let bz = min(255.0, max(0.0, c.z))
            rSum += rx
            gSum += gy
            bSum += bz
            rBins[Int((rx * fineScale).rounded())] += 1
            gBins[Int((gy * fineScale).rounded())] += 1
            bBins[Int((bz * fineScale).rounded())] += 1

            let luma = MeasuredFrame.luma(SIMD3(rx, gy, bz))
            let maxC = max(rx, max(gy, bz))
            let minC = min(rx, min(gy, bz))
            let sat = maxC > 1e-6 ? (maxC - minC) / maxC : 0.0
            totalSat += sat

            let band = min(brightnessBands - 1, max(0, Int(luma / (256.0 / Double(brightnessBands)))))
            satSums[band] += sat
            satCounts[band] += 1

            if sat > 0.05, let hue = hueDegrees(SIMD3(rx, gy, bz)) {
                let rad = hue * .pi / 180.0
                if luma < 64.0 {
                    shadowSin += sin(rad)
                    shadowCos += cos(rad)
                    shadowCount += 1
                } else if luma >= 192.0 {
                    highSin += sin(rad)
                    highCos += cos(rad)
                    highCount += 1
                }
            }
        }

        func circularMean(_ s: Double, _ c: Double, _ n: Int) -> Double? {
            guard n > 0 else { return nil }
            let meanSin = s / Double(n)
            let meanCos = c / Double(n)
            guard hypot(meanSin, meanCos) > minimumHueResultant else { return nil }
            let deg = atan2(meanSin, meanCos) * 180.0 / .pi
            return deg < 0 ? deg + 360.0 : deg
        }

        return ToneColorMetrics(
            red: summarize(fineBins: rBins, sum: rSum, count: count),
            green: summarize(fineBins: gBins, sum: gSum, count: count),
            blue: summarize(fineBins: bBins, sum: bSum, count: count),
            shadowHueDegrees: circularMean(shadowSin, shadowCos, shadowCount),
            highlightHueDegrees: circularMean(highSin, highCos, highCount),
            saturationByBrightness: zip(satSums, satCounts).map { $1 > 0 ? $0 / Double($1) : 0.0 },
            meanSaturation: totalSat * invCount
        )
    }

    /// HSV hue in degrees `[0, 360)`, or nil for achromatic pixels.
    static func hueDegrees(_ c: SIMD3<Double>) -> Double? {
        let maxC = max(c.x, max(c.y, c.z))
        let minC = min(c.x, min(c.y, c.z))
        let delta = maxC - minC
        guard delta > 1e-6 else { return nil }
        var hue: Double
        if maxC == c.x {
            hue = 60.0 * ((c.y - c.z) / delta)
        } else if maxC == c.y {
            hue = 60.0 * (((c.z - c.x) / delta) + 2.0)
        } else {
            hue = 60.0 * (((c.x - c.y) / delta) + 4.0)
        }
        if hue < 0 { hue += 360.0 }
        return hue
    }

    private static func summarize(fineBins: [Int], sum: Double, count: Int) -> ChannelSummary {
        let invN = 1.0 / Double(max(1, count))
        let mean = sum * invN
        let binStep = 255.0 / Double(quantileBins - 1)
        func quantile(_ q: Double) -> Double {
            guard count > 0 else { return 0 }
            let target = Int((q * Double(count - 1)).rounded())
            var cumulative = 0
            for (i, c) in fineBins.enumerated() {
                cumulative += c
                if cumulative > target {
                    return Double(i) * binStep
                }
            }
            return 255.0
        }
        var hist = [Double](repeating: 0, count: histogramBins)
        let binsPerCoarse = quantileBins / histogramBins
        for (i, c) in fineBins.enumerated() where c > 0 {
            let coarse = min(histogramBins - 1, i / binsPerCoarse)
            hist[coarse] += Double(c) * invN
        }
        return ChannelSummary(mean: mean, p05: quantile(0.05), p50: quantile(0.50), p95: quantile(0.95), histogram: hist)
    }
}

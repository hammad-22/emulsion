import Foundation
import simd

/// Whole-frame tone and color statistics: per-channel histograms, shadow/highlight hue, and saturation by brightness (MOV-175).
public struct ToneColorMetrics: Codable, Sendable, Equatable {
    public static let histogramBins = 16
    public static let brightnessBands = 5
    /// Fine histogram bins (0.25-code resolution) for O(N) constant-memory quantile calculation.
    private static let quantileBins = 1024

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
    /// Hue and saturation are measured on means of blocks this wide, to average color grain down.
    private static let blockSize = 8
    /// Each block's color is multiplied by that of the block this many to its right. Their grain is unrelated and cancels
    /// over many pairs, where one block's own saturation is never negative and would add up.
    private static let pairDistance = 2
    /// Blocks darker than this (largest channel, codes) have no meaningful HSV saturation.
    private static let minimumBlockCode = 8.0
    /// Least saturation of the mean color for it to have a hue.
    private static let minimumHueSaturation = 0.02

    /// Hue (degrees, 0–360) of the mean color of the shadows (`luma < 64`); nil if they are neutral on average.
    public let shadowHueDegrees: Double?
    /// The same for the highlights (`luma >= 192`).
    public let highlightHueDegrees: Double?
    /// RMS saturation across 5 equal luma bands spanning `[0, 256)` (`51.2` codes each); nil for a band no block falls in.
    /// A color's saturation is its distance from gray over its largest channel, 1 for a pure primary or secondary.
    public let saturationByBrightness: [Double?]
    /// The same over every band.
    public let meanSaturation: Double?

    public static func measure(_ frame: MeasuredFrame) -> ToneColorMetrics {
        let count = frame.codes.count
        var rBins = [Int](repeating: 0, count: quantileBins)
        var gBins = [Int](repeating: 0, count: quantileBins)
        var bBins = [Int](repeating: 0, count: quantileBins)
        var rSum = 0.0
        var gSum = 0.0
        var bSum = 0.0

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

        }

        var squares = [[Double]](repeating: [], count: brightnessBands)
        var shadows = SIMD3<Double>.zero
        var highlights = SIMD3<Double>.zero
        for row in blockMeans(frame) {
            for (column, color) in row.enumerated() where color.max() >= minimumBlockCode {
                let luma = MeasuredFrame.luma(color)
                if luma < 64 { shadows += color } else if luma >= 192 { highlights += color }
                guard column + pairDistance < row.count, row[column + pairDistance].max() >= minimumBlockCode else { continue }
                let band = min(brightnessBands - 1, Int(luma / (256.0 / Double(brightnessBands))))
                squares[band].append(simd_dot(chroma(color), chroma(row[column + pairDistance])))
            }
        }
        func rootMean(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : max(0, values.reduce(0, +) / Double(values.count)).squareRoot()
        }

        return ToneColorMetrics(
            red: summarize(fineBins: rBins, sum: rSum, count: count),
            green: summarize(fineBins: gBins, sum: gSum, count: count),
            blue: summarize(fineBins: bBins, sum: bSum, count: count),
            shadowHueDegrees: hue(ofMean: shadows),
            highlightHueDegrees: hue(ofMean: highlights),
            saturationByBrightness: squares.map(rootMean),
            meanSaturation: rootMean(squares.flatMap { $0 })
        )
    }

    /// A color's offset from gray over its largest channel, scaled so a pure primary has length 1.
    private static func chroma(_ c: SIMD3<Double>) -> SIMD3<Double> {
        (c - SIMD3(repeating: c.sum() / 3)) * (1.5.squareRoot() / c.max())
    }

    private static func saturation(_ c: SIMD3<Double>) -> Double { c.max() > 0 ? (c.max() - c.min()) / c.max() : 0 }

    /// Works on a sum of colors too: hue and saturation don't depend on scale.
    private static func hue(ofMean sum: SIMD3<Double>) -> Double? {
        saturation(sum) >= minimumHueSaturation ? HueStatistics.degrees(sum) : nil
    }

    private static func blockMeans(_ frame: MeasuredFrame) -> [[SIMD3<Double>]] {
        stride(from: 0, through: frame.height - blockSize, by: blockSize).map { top in
            stride(from: 0, through: frame.width - blockSize, by: blockSize).map { left in
                var sum = SIMD3<Double>.zero
                for y in top..<top + blockSize {
                    for x in left..<left + blockSize { sum += frame.codes[y * frame.width + x] }
                }
                return sum / Double(blockSize * blockSize)
            }
        }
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

import Foundation
import simd

/// Whole-frame tone and color statistics: per-channel histograms, shadow/highlight hue, and saturation by brightness.
struct ToneColorMetrics: Codable, Sendable, Equatable {
    static let histogramBins = 16
    static let brightnessBands = 5
    static let bandWidth = 256 / Double(brightnessBands)
    /// Fine histogram bins (0.25-code resolution) for O(N) constant-memory quantile calculation.
    private static let quantileBins = 1024

    /// Hue and saturation are measured on means of blocks this wide, to average color grain down.
    private static let blockSize = 8
    /// Each block's color is multiplied by those of the blocks this many to its right and below. Their grain is unrelated and cancels
    /// over many pairs, where one block's own saturation is never negative and would add up.
    private static let pairDistance = 2
    /// Blocks darker than this (largest channel, codes) have no meaningful HSV saturation.
    private static let minimumBlockCode = 8.0
    /// Least saturation of the mean color for it to have a hue.
    private static let minimumHueSaturation = 0.02

    struct ChannelSummary: Codable, Sendable, Equatable {
        let mean: Double
        let p05: Double
        let p50: Double
        let p95: Double
        /// 16 normalized histogram bins spanning `[0, 255]`, summing to 1.
        let histogram: [Double]
    }

    let red: ChannelSummary
    let green: ChannelSummary
    let blue: ChannelSummary
    /// Hue (degrees, 0–360) of the mean color of the shadows (`luma < 64`); nil if they are neutral on average.
    let shadowHueDegrees: Double?
    /// The same for the highlights (`luma >= 192`).
    let highlightHueDegrees: Double?
    /// RMS saturation across 5 equal luma bands spanning `[0, 256)` (`51.2` codes each); nil for a band without a pair of blocks.
    /// A color's saturation is its distance from gray over its largest channel, 1 for a pure primary or secondary.
    let saturationByBrightness: [Double?]
    /// The same over every band.
    let meanSaturation: Double?

    static func measure(_ frame: MeasuredFrame) -> ToneColorMetrics {
        var squares = [[Double]](repeating: [], count: brightnessBands)
        var shadows = SIMD3<Double>.zero
        var highlights = SIMD3<Double>.zero
        func band(_ color: SIMD3<Double>) -> Int { min(brightnessBands - 1, Int(MeasuredFrame.luma(color) / bandWidth)) }
        let blocks = blockMeans(frame)
        for (row, colors) in blocks.enumerated() {
            for (column, color) in colors.enumerated() where color.max() >= minimumBlockCode {
                switch BrightnessZone(luma: MeasuredFrame.luma(color)) {
                case .shadows: shadows += color
                case .midtones: break
                case .highlights: highlights += color
                }
                for (otherRow, otherColumn) in [(row, column + pairDistance), (row + pairDistance, column)]
                where otherRow < blocks.count && otherColumn < colors.count {
                    let other = blocks[otherRow][otherColumn]
                    guard other.max() >= minimumBlockCode else { continue }
                    let square = simd_dot(chroma(color), chroma(other))
                    squares[band(color)].append(square)
                    squares[band(other)].append(square)
                }
            }
        }
        func rootMean(_ values: [Double]) -> Double? {
            values.mean.map { max(0, $0).squareRoot() }
        }

        return ToneColorMetrics(
            red: summarize(frame.codes, channel: 0),
            green: summarize(frame.codes, channel: 1),
            blue: summarize(frame.codes, channel: 2),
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

    private static func summarize(_ codes: [SIMD3<Double>], channel: Int) -> ChannelSummary {
        let count = codes.count
        var fineBins = [Int](repeating: 0, count: quantileBins)
        var sum = 0.0
        let fineScale = Double(quantileBins - 1) / 255.0
        for color in codes {
            let code = min(255.0, max(0.0, color[channel]))
            sum += code
            fineBins[Int((code * fineScale).rounded())] += 1
        }
        let invN = 1.0 / Double(count)
        let mean = sum * invN
        let binStep = 255.0 / Double(quantileBins - 1)
        func quantile(_ q: Double) -> Double {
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

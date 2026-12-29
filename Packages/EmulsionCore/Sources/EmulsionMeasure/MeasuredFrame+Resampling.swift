import Foundation
import simd

extension MeasuredFrame {
    /// Images are measured at least this much coarser than their own pixels, so the filter below is well sampled.
    static let minimumReduction = 1.5
    /// The filter's standard deviation in new pixels. A Gaussian this wide passes the same share of the grain whatever
    /// the ratio; averaging over pixel areas would blur some pixels more than others at ratios like 1.01.
    private static let filterSigma = 0.6
    private static let filterReach = 3.0

    /// The frame filtered down to `longEdge` pixels in linear light. Grain RMS depends on the pixel's size on the film,
    /// so frames are compared at one pitch. A frame already at or under `longEdge` is returned unchanged.
    func resampled(toLongEdge longEdge: Int) -> MeasuredFrame {
        precondition(longEdge > 0, "longEdge must be positive")
        guard longEdge < max(width, height) else { return self }
        let scale = Double(longEdge) / Double(max(width, height))
        let newWidth = max(1, Int((Double(width) * scale).rounded()))
        let newHeight = max(1, Int((Double(height) * scale).rounded()))

        // Linear light in x, y, z; the clipped share in w.
        let columns = Self.filter(from: width, to: newWidth)
        var narrowed: [SIMD4<Double>] = []
        narrowed.reserveCapacity(newWidth * height)
        for y in 0..<height {
            let start = y * width
            let line = (start..<start + width).map { i in
                SIMD4(
                    Self.decodeChannel(codes[i].x), Self.decodeChannel(codes[i].y), Self.decodeChannel(codes[i].z),
                    Double(clippedShare[i]))
            }
            for (first, weights) in columns {
                var sum = SIMD4<Double>.zero
                for (offset, weight) in weights.enumerated() { sum += line[first + offset] * weight }
                narrowed.append(sum)
            }
        }

        var result: [SIMD3<Double>] = []
        var clipped: [Float] = []
        result.reserveCapacity(newWidth * newHeight)
        clipped.reserveCapacity(newWidth * newHeight)
        for (first, weights) in Self.filter(from: height, to: newHeight) {
            for x in 0..<newWidth {
                var sum = SIMD4<Double>.zero
                for (offset, weight) in weights.enumerated() { sum += narrowed[(first + offset) * newWidth + x] * weight }
                result.append(SIMD3(Self.encodeChannel(sum.x), Self.encodeChannel(sum.y), Self.encodeChannel(sum.z)))
                clipped.append(Float(sum.w))
            }
        }
        return MeasuredFrame(
            name: name, width: newWidth, height: newHeight, frameWidthMillimetres: frameWidthMillimetres, codes: result,
            clippedShare: clipped)
    }

    /// For each of `newCount` pixels, the first source pixel it reads and the weights from there, summing to 1.
    private static func filter(from count: Int, to newCount: Int) -> [(first: Int, weights: [Double])] {
        let ratio = Double(count) / Double(newCount)
        let sigma = filterSigma * ratio
        return (0..<newCount).map { i in
            let center = (Double(i) + 0.5) * ratio - 0.5
            let first = max(0, Int((center - filterReach * sigma).rounded(.up)))
            let last = min(count - 1, Int(center + filterReach * sigma))
            let weights = (first...max(first, last)).map { exp(-0.5 * pow((Double($0) - center) / sigma, 2)) }
            let total = weights.reduce(0, +)
            return (first, weights.map { $0 / total })
        }
    }
}

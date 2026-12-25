import CryptoKit
import Foundation
import simd

/// The true light of the photo's clipped highlights, measured per cell from darker frames or a gain map (MOV-158). The
/// film and halation read it instead of guessing the energy of clipped lights.
///
/// Cells are row-major, top row first, over an image of `imageWidth` × `imageHeight` pixels. Cell edges are
/// n = `blockSize(width:height:)` pixels, counted from the image's bottom-left corner (Core Image's origin), so a
/// partial row is the top one. See docs/ENGINE.md, "Measured clipped highlights".
public struct HighlightEnergyMap: Sendable, Equatable {
    /// Where the true light came from.
    public enum Source: String, Codable, Sendable { case darkFrame, gainMap }

    public let width: Int
    public let height: Int
    /// The size of the image the map was measured on.
    public let imageWidth: Int
    public let imageHeight: Int
    /// RGBA per cell: the mean true light of the cell's clipped pixels in r, g, b (working space at the measurement's
    /// white balance, as shot for dark frames), relative to the clip level, then the lower-bound share (0…1).
    public let values: [Float]
    public let source: Source
    /// Stops over the clip level the measurement could reach before it saturated.
    public let ceilingStops: Double
    /// The measurement's clipped weight, mean per cell.
    public let clippedShare: Double
    /// Share of the measurement's clipped weight that saturated, so only a lower bound is known.
    public let lowerBoundShare: Double
    /// Share of the clipped scene light (w·max channel) in cells where the measurement has under `unmatchedRatio` of
    /// it: light that moved between the frames, which gets no added energy (unless flagged as a lower bound).
    public let unmatchedShare: Double
    /// Per cell (top row first), where the cell is a lower bound, the light the look's estimate may reach, as stops over
    /// the clip level of a neutral light (`UnmatchedPolicy.cappedEstimate`); `maxStops` and nil mean no cap.
    public let lowerBoundCeilingStops: [Float]?
    /// Some cell is at least partly a lower bound, so the renderer runs the look's estimate there.
    public let hasLowerBounds: Bool
    /// Identifies the map (its cells, sizes, source and ceilings), so a cache can key on it without holding it.
    let digest: SHA256Digest

    /// The halo is convolved on a 40 µm grid, about 900 cells across a 36 mm frame; finer cells can't change it.
    public static let maxLongEdge = 1024
    /// Most stops over the clip level a cell's light may be: 2^15 keeps the half-float glow finite.
    public static let maxStops = 15.0
    /// The largest light a cell may hold, relative to the clip level.
    static var maxLight: Double { exp2(maxStops) }
    /// Below this clipped light a cell has nothing to measure.
    static let emptyEnergy = 1e-12
    /// A cell whose measured clipped light is under this share of its scene's clipped light is unmatched.
    static let unmatchedRatio = 0.5
    static let channels = 4

    init(
        width: Int, height: Int, imageWidth: Int, imageHeight: Int, values: [Float], source: Source, ceilingStops: Double,
        clippedShare: Double, lowerBoundShare: Double, unmatchedShare: Double, lowerBoundCeilingStops: [Float]? = nil
    ) {
        precondition(values.count == width * height * Self.channels)
        precondition(lowerBoundCeilingStops.map { $0.count == width * height } ?? true)
        self.width = width
        self.height = height
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.values = values
        self.source = source
        self.ceilingStops = ceilingStops
        self.clippedShare = clippedShare
        self.lowerBoundShare = lowerBoundShare
        self.unmatchedShare = unmatchedShare
        self.lowerBoundCeilingStops = lowerBoundCeilingStops
        var hasher = SHA256()
        for size in [width, height, imageWidth, imageHeight] { withUnsafeBytes(of: size) { hasher.update(bufferPointer: $0) } }
        withUnsafeBytes(of: ceilingStops) { hasher.update(bufferPointer: $0) }
        hasher.update(data: Data(source.rawValue.utf8))
        values.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        lowerBoundCeilingStops?.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        digest = hasher.finalize()
        hasLowerBounds = stride(from: Self.channels - 1, to: values.count, by: Self.channels).contains { values[$0] > 0 }
    }

    /// Input pixels per cell edge.
    var block: Int { Self.blockSize(width: imageWidth, height: imageHeight) }

    /// The cell's measured light relative to the clip level and its lower-bound share.
    public func cell(x: Int, y: Int) -> (light: SIMD3<Double>, lowerBoundShare: Double) {
        let i = (y * width + x) * Self.channels
        return (SIMD3(Double(values[i]), Double(values[i + 1]), Double(values[i + 2])), Double(values[i + 3]))
    }

    /// The cell holding pixel (x, y) of the measured image, top row first.
    public func cell(atPixelX x: Int, y: Int) -> (light: SIMD3<Double>, lowerBoundShare: Double) {
        cell(x: x / block, y: height - 1 - (imageHeight - 1 - y) / block)
    }

    /// The map sampled bilinearly (edges clamped) at pixel (x, y) of the measured image, top row first, as
    /// `image(over:)` samples it for the kernels: (light r, g, b relative to the clip level, lower-bound share).
    func sampled(atPixelX x: Int, y: Int) -> SIMD4<Double> {
        let n = Double(block)
        let u = (Double(x) + 0.5) / n - 0.5
        let v = (Double(imageHeight - 1 - y) + 0.5) / n - 0.5
        let (x0, y0) = (Int(floor(u)), Int(floor(v)))
        let (tx, ty) = (u - floor(u), v - floor(v))
        func value(_ cx: Int, _ cy: Int) -> SIMD4<Double> {
            let column = min(max(cx, 0), width - 1)
            let row = height - 1 - min(max(cy, 0), height - 1)
            let (light, share) = cell(x: column, y: row)
            return SIMD4(light, share)
        }
        let bottom = value(x0, y0) * (1 - tx) + value(x0 + 1, y0) * tx
        let top = value(x0, y0 + 1) * (1 - tx) + value(x0 + 1, y0 + 1) * tx
        return bottom * (1 - ty) + top * ty
    }

    /// Cells across and down for an image of this size.
    static func gridSize(imageWidth: Int, imageHeight: Int) -> (width: Int, height: Int) {
        let n = blockSize(width: imageWidth, height: imageHeight)
        return ((imageWidth + n - 1) / n, (imageHeight + n - 1) / n)
    }

    /// Input pixels per cell edge: the smallest power of two that keeps the map's long edge within `maxLongEdge`.
    static func blockSize(width: Int, height: Int) -> Int {
        var block = 1
        while (max(width, height) + block - 1) / block > maxLongEdge { block *= 2 }
        return block
    }
}

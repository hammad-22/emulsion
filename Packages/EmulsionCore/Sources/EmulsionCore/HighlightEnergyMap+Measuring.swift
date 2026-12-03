import Foundation
import simd

/// The map's definition, on the CPU: the mirror of `Kernels.highlightEnergyMap` (kernels `highlightClippedLight`,
/// `highlightMeasureWeights`, `halationTentAverage`, `highlightCellTent` and `highlightEnergyCells`).
extension HighlightEnergyMap {
    /// Builds the map from the photo's scene light S and a registered measurement of the true light T, all row-major,
    /// top row first. `saturated` marks pixels where the measurement hit its ceiling or is missing.
    ///
    /// Per cell, A = mean w_T·T, B = mean w_S·S, U = mean w_T, V = mean w_T·saturated (w the clipped weight of
    /// `Halation.clippedWeight`), each a tent-weighted mean onto the cell grid (`tentAveraged`, the kernel
    /// `halationTentAverage`), then smoothed over cells by a 3×3 tent (`cellTent`). The cell's light Q = A/U (the mean
    /// true light of its clipped pixels) relative to the clip level, the share V/U. B finds light with no counterpart in
    /// the measurement (`unmatchedShare`, the matching). The frames are registered to about a cell, so a light is
    /// measured per neighbourhood, not per pixel: a pixel-wise ratio lost 1.8–3.5 stops on small lamps at a 3 px shift
    /// (measured, `HighlightEnergyProof`).
    static func measured(
        scene: [SIMD3<Float>], trueLight: [SIMD3<Float>], saturated: [Bool], width: Int, height: Int, clipLevel: Double,
        source: Source, ceilingStops: Double
    ) -> HighlightEnergyMap {
        precondition(scene.count == width * height && trueLight.count == scene.count && saturated.count == scene.count)
        let energy = Halation.clippedRange(clipLevel: clipLevel)
        let count = width * height
        var trueSums = [SIMD3<Double>](repeating: .zero, count: count)
        var sceneSums = trueSums
        var weights = trueSums
        // Bottom row first, as Core Image counts the grid.
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let j = (height - 1 - y) * width + x
                let s = SIMD3<Double>(scene[i])
                let t = SIMD3<Double>(trueLight[i])
                let wT = Halation.clippedWeight(t, energy: energy)
                sceneSums[j] = Halation.clippedLight(s, energy: energy)[SIMD3(0, 1, 2)]
                trueSums[j] = Halation.clippedLight(t, energy: energy)[SIMD3(0, 1, 2)]
                weights[j] = SIMD3(wT, saturated[i] ? wT : 0, Halation.clippedWeight(s, energy: energy) * s.max())
            }
        }
        let n = Double(blockSize(width: width, height: height))
        func cells(_ values: [SIMD3<Double>]) -> Plane {
            Plane(values: values, width: width, height: height).tentAveraged(factor: n).cellTent()
        }
        return cellMap(
            trueSums: cells(trueSums), sceneSums: cells(sceneSums), weights: cells(weights), clipLevel: clipLevel,
            imageWidth: width, imageHeight: height, source: source, ceilingStops: ceilingStops)
    }

    /// The map from the smoothed cell planes (bottom row first): light and share per cell (`highlightEnergyCells`), and
    /// the photo's statistics. Shared by the CPU definition and the GPU build, which reads its planes back.
    static func cellMap(
        trueSums: Plane, sceneSums: Plane, weights: Plane, clipLevel: Double, imageWidth: Int, imageHeight: Int, source: Source,
        ceilingStops: Double
    ) -> HighlightEnergyMap {
        let (width, height) = (sceneSums.width, sceneSums.height)
        var values = [Float](repeating: 0, count: width * height * channels)
        var (clipped, saturated, scene, unmatched) = (0.0, 0.0, 0.0, 0.0)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let (a, b, w) = (trueSums.values[i], sceneSums.values[i], weights.values[i])
                let light = cellLight(trueSum: a, weight: w.x, clipLevel: clipLevel)
                let share = w.x > emptyEnergy ? w.y / w.x : 0
                let cell = ((height - 1 - y) * width + x) * channels
                for (c, value) in [light.x, light.y, light.z, share].enumerated() { values[cell + c] = Float(value) }
                clipped += w.x
                saturated += w.y
                scene += w.z
                if a.max() < unmatchedRatio * b.max() { unmatched += w.z }
            }
        }
        return HighlightEnergyMap(
            width: width, height: height, imageWidth: imageWidth, imageHeight: imageHeight, values: values, source: source,
            ceilingStops: ceilingStops, clippedShare: clipped / Double(width * height),
            lowerBoundShare: clipped > emptyEnergy ? saturated / clipped : 0, unmatchedShare: scene > emptyEnergy ? unmatched / scene : 0)
    }

    /// The mean true light of clipped pixels relative to the clip level, clamp(A / (U·clip), 0, maxLight) per channel
    /// where U holds clipped weight, else 0 (kernel `highlightEnergyCells`).
    static func cellLight(trueSum a: SIMD3<Double>, weight u: Double, clipLevel: Double) -> SIMD3<Double> {
        guard u > emptyEnergy else { return .zero }
        return simd_clamp(a / (u * clipLevel), .zero, SIMD3(repeating: maxLight))
    }

    /// Three channels per pixel, bottom row first.
    struct Plane {
        var values: [SIMD3<Double>]
        let width: Int
        let height: Int

        /// Resampled to cells of `factor` pixels from the origin, as `Kernels.tentAveraged` (x, then y); unchanged at 1.
        func tentAveraged(factor: Double) -> Plane {
            guard factor > 1 else { return self }
            let columns = Int((Double(width) / factor).rounded(.up))
            let rows = Int((Double(height) / factor).rounded(.up))
            var alongX = Plane(values: Array(repeating: .zero, count: columns * height), width: columns, height: height)
            for y in 0..<height {
                for x in 0..<columns {
                    alongX.values[y * columns + x] = Self.tent(cell: x, factor: factor, count: width) { values[y * width + $0] }
                }
            }
            var result = Plane(values: Array(repeating: .zero, count: columns * rows), width: columns, height: rows)
            for y in 0..<rows {
                for x in 0..<columns {
                    result.values[y * columns + x] = Self.tent(cell: y, factor: factor, count: height) {
                        alongX.values[$0 * columns + x]
                    }
                }
            }
            return result
        }

        /// One axis of `halationTentAverage`: weights 1 − |distance|/factor around the cell's centre, normalized.
        private static func tent(cell: Int, factor: Double, count: Int, _ value: (Int) -> SIMD3<Double>) -> SIMD3<Double> {
            let centre = (Double(cell) + 0.5) * factor
            var (sum, total) = (SIMD3<Double>.zero, 0.0)
            for i in max(Int(floor(centre - factor)), 0)...min(Int(ceil(centre + factor)), count - 1) {
                let w = max(1 - abs(Double(i) + 0.5 - centre) / factor, 0)
                sum += w * value(i)
                total += w
            }
            return sum / max(total, 1e-6)
        }

        /// Each cell averaged with its neighbours by the 3×3 tent (1, 2, 1) ⊗ (1, 2, 1), renormalized at the edges
        /// (kernel `highlightCellTent`).
        func cellTent() -> Plane {
            var result = self
            for y in 0..<height {
                for x in 0..<width {
                    var (sum, total) = (SIMD3<Double>.zero, 0.0)
                    for j in -1...1 {
                        for i in -1...1 where (0..<width).contains(x + i) && (0..<height).contains(y + j) {
                            let w = Double((2 - abs(i)) * (2 - abs(j)))
                            sum += w * values[(y + j) * width + x + i]
                            total += w
                        }
                    }
                    result.values[y * width + x] = sum / total
                }
            }
            return result
        }
    }
}

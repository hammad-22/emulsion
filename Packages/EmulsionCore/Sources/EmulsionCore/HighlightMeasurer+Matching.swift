import Foundation
import simd

/// Local matching of lights that moved between the frames, and the unmatched policy (MOV-158), on the map's cells on
/// the CPU: clipped lights are sparse, so this is connected cells, not pixels.
extension HighlightMeasurer {
    /// How far (edge to edge, on a 36 mm frame) a clipped light in the main frame looks for its moved counterpart: about
    /// 4% of the frame width, past a car's or a walker's motion between burst frames at close range, short of the
    /// spacing of most separate lights. An engineering choice, unverified on real traffic.
    static let matchWindowMillimetres = 1.5
    /// Lights searched per side, brightest first; the rest stay unmatched (the policy applies) or are ignored.
    static let maxLights = 512
    /// A light whose brightest cell holds less clipped light than this share of the clip is noise, not a light.
    static let lightCellShare = 0.01
    /// A source used for the capped estimate counts as measured when this share of its clipped light was matched.
    static let measuredSourceShare = 0.5
    /// Sources of similar clipped area, for the capped estimate: within this factor of the unmatched light's area.
    static let similarAreaFactor = 4

    /// Where the main frame's clipped light got its energy, as shares of it (w·max channel).
    struct LightShares {
        var measured = 0.0
        var matched = 0.0
        var lowerBound = 0.0
        var unmatched = 0.0
    }

    /// The cells after matching, with the photo's statistics.
    struct MatchedCells {
        let cells: HighlightEnergyCells
        let width: Int
        let height: Int
        let values: [Float]
        let ceiling: [Float]?
        let shares: LightShares
        let clippedShare: Double
        let lowerBoundShare: Double

        func map(source: HighlightEnergyMap.Source, ceilingStops: Double) -> HighlightEnergyMap {
            HighlightEnergyMap(
                width: width, height: height, imageWidth: cells.imageWidth, imageHeight: cells.imageHeight, values: values,
                source: source, ceilingStops: ceilingStops, clippedShare: clippedShare, lowerBoundShare: lowerBoundShare,
                unmatchedShare: shares.unmatched, lowerBoundCeilingStops: ceiling)
        }
    }

    /// Connected cells (8-neighbours) of one kind, with their sums.
    struct Light {
        var cells: [Int] = []
        var sceneSum = SIMD3<Double>.zero
        var trueSum = SIMD3<Double>.zero
        var trueWeight = 0.0
        var saturatedWeight = 0.0
        var peak = 0.0
        var centroid = SIMD2<Double>.zero
        var lower = SIMD2<Int>(repeating: .max)
        var upper = SIMD2<Int>(repeating: .min)

        /// Cells between the two lights' bounding boxes, 0 when they touch or overlap.
        func gap(to other: Light) -> Double {
            let below = SIMD2<Double>(simd_max(other.lower &- upper, lower &- other.upper) &- 1)
            return simd_length(simd_max(below, .zero))
        }
    }

    /// Clipped light in the main frame with no counterpart in its neighbourhood (A < `unmatchedRatio`·B, the builder's
    /// test) is matched to the nearest unassigned light seen only in the true light within `matchWindowMillimetres`,
    /// taking its light (ΣA ÷ ΣU over it, the cells' own definition); what stays unmatched follows `policy`.
    static func matched(_ cells: HighlightEnergyCells, clipLevel: Double, policy: UnmatchedPolicy) -> MatchedCells {
        let (width, height) = (cells.sceneSums.width, cells.sceneSums.height)
        let a = topRowFirst(cells.trueSums)
        let b = topRowFirst(cells.sceneSums)
        let w = topRowFirst(cells.weights)
        let empty = HighlightEnergyMap.emptyEnergy
        let ratio = HighlightEnergyMap.unmatchedRatio
        let isUnmatched = (0..<a.count).map { b[$0].max() > empty && a[$0].max() < ratio * b[$0].max() }
        let isTrueOnly = (0..<a.count).map { a[$0].max() > empty && b[$0].max() < ratio * a[$0].max() }
        let significant = lightCellShare * clipLevel
        func lights(_ member: [Bool]) -> [Light] {
            connected(member, width: width, height: height, a: a, b: b, w: w)
        }
        let sceneLights = lights(isUnmatched).filter { $0.peak >= significant }.sorted { $0.sceneSum.max() > $1.sceneSum.max() }
        var trueLights = lights(isTrueOnly).filter { trueOnlyPeak($0, a) >= significant }
            .sorted { $0.trueSum.max() > $1.trueSum.max() }
        trueLights = Array(trueLights.prefix(maxLights))
        let block = Double(HighlightEnergyMap.blockSize(width: cells.imageWidth, height: cells.imageHeight))
        let window =
            matchWindowMillimetres / (Halation.millimetresPerPixel(longEdge: Double(max(cells.imageWidth, cells.imageHeight))) * block)
        var values = cells.values
        var isMatched = [Bool](repeating: false, count: a.count)
        var assigned = [Bool](repeating: false, count: trueLights.count)
        for light in sceneLights.prefix(maxLights) {
            let nearest = trueLights.indices.filter { !assigned[$0] && light.gap(to: trueLights[$0]) <= window }
                .min { simd_distance(light.centroid, trueLights[$0].centroid) < simd_distance(light.centroid, trueLights[$1].centroid) }
            guard let nearest else { continue }
            assigned[nearest] = true
            let found = trueLights[nearest]
            let measured = HighlightEnergyMap.cellLight(trueSum: found.trueSum, weight: found.trueWeight, clipLevel: cells.clipLevel)
            let share = found.trueWeight > empty ? found.saturatedWeight / found.trueWeight : 0
            for cell in light.cells {
                for (c, value) in [measured.x, measured.y, measured.z, share].enumerated() { values[cell * 4 + c] = Float(value) }
                isMatched[cell] = true
            }
        }
        let stillUnmatched = (0..<a.count).map { isUnmatched[$0] && !isMatched[$0] }
        var ceiling: [Float]?
        if policy == .cappedEstimate {
            ceiling = ceilingStops(unmatched: stillUnmatched, values: values, width: width, height: height, a: a, b: b, w: w)
        }
        for cell in 0..<a.count where stillUnmatched[cell] {
            for c in 0..<3 { values[cell * 4 + c] = 0 }
            values[cell * 4 + 3] = policy == .noBoost ? 0 : 1
        }
        var shares = LightShares()
        var (total, clipped, saturated) = (0.0, 0.0, 0.0)
        for cell in 0..<a.count {
            clipped += w[cell].x
            saturated += w[cell].y
            let light = w[cell].z
            guard light > 0 else { continue }
            total += light
            let share = Double(cells.values[cell * 4 + 3])
            if stillUnmatched[cell] {
                shares.unmatched += light
            } else if isMatched[cell] {
                let matchedShare = Double(values[cell * 4 + 3])
                shares.matched += light * (1 - matchedShare)
                shares.lowerBound += light * matchedShare
            } else {
                shares.measured += light * (1 - share)
                shares.lowerBound += light * share
            }
        }
        if total > 0 {
            shares = LightShares(
                measured: shares.measured / total, matched: shares.matched / total, lowerBound: shares.lowerBound / total,
                unmatched: shares.unmatched / total)
        }
        return MatchedCells(
            cells: cells, width: width, height: height, values: values, ceiling: ceiling, shares: shares,
            clippedShare: clipped / Double(a.count), lowerBoundShare: clipped > empty ? saturated / clipped : 0)
    }

    /// Per cell, the light the estimate may reach as stops over the clip level (`UnmatchedPolicy.cappedEstimate`): in
    /// each unmatched light, the median measured light of the photo's measured sources (connected clipped light,
    /// `measuredSourceShare` of it matched; each the mean of its cells' stops over the clip level, weighted by their
    /// clipped light) within `similarAreaFactor` of its area; `HighlightEnergyMap.maxStops` (no cap) elsewhere or with none.
    private static func ceilingStops(
        unmatched: [Bool], values: [Float], width: Int, height: Int, a: [SIMD3<Double>], b: [SIMD3<Double>], w: [SIMD3<Double>]
    ) -> [Float] {
        let sources = connected(b.map { $0.max() > HighlightEnergyMap.emptyEnergy }, width: width, height: height, a: a, b: b, w: w)
        var measured = [(area: Int, stops: Double)]()
        for source in sources {
            var (matchedLight, light, stops) = (0.0, 0.0, 0.0)
            for cell in source.cells {
                light += b[cell].max()
                guard !unmatched[cell] else { continue }
                matchedLight += b[cell].max()
                let cellLight = SIMD3(Double(values[cell * 4]), Double(values[cell * 4 + 1]), Double(values[cell * 4 + 2]))
                stops += b[cell].max() * HighlightEnergyMap.stopsOverClip(cellLight)
            }
            if light > 0, matchedLight >= measuredSourceShare * light { measured.append((source.cells.count, stops / matchedLight)) }
        }
        var ceiling = [Float](repeating: Float(HighlightEnergyMap.maxStops), count: unmatched.count)
        for light in connected(unmatched, width: width, height: height, a: a, b: b, w: w) {
            let area = light.cells.count
            let similar = measured.filter { $0.area * similarAreaFactor >= area && $0.area <= area * similarAreaFactor }.map(\.stops)
            guard let cap = median(similar) else { continue }
            for cell in light.cells { ceiling[cell] = Float(cap) }
        }
        return ceiling
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// The brightest true-light cell of a light, the peak `connected` takes from the scene.
    private static func trueOnlyPeak(_ light: Light, _ a: [SIMD3<Double>]) -> Double {
        light.cells.map { a[$0].max() }.max() ?? 0
    }

    /// The cells where `member` holds, grouped into 8-connected lights (cells top row first).
    static func connected(
        _ member: [Bool], width: Int, height: Int, a: [SIMD3<Double>], b: [SIMD3<Double>], w: [SIMD3<Double>]
    ) -> [Light] {
        var seen = [Bool](repeating: false, count: member.count)
        var lights = [Light]()
        for start in member.indices where member[start] && !seen[start] {
            var light = Light()
            var stack = [start]
            seen[start] = true
            var weighted = (SIMD2<Double>.zero, 0.0)
            while let cell = stack.popLast() {
                let position = SIMD2(cell % width, cell / width)
                light.cells.append(cell)
                light.sceneSum += b[cell]
                light.trueSum += a[cell]
                light.trueWeight += w[cell].x
                light.saturatedWeight += w[cell].y
                light.peak = max(light.peak, b[cell].max())
                light.lower = simd_min(light.lower, position)
                light.upper = simd_max(light.upper, position)
                let mass = max(a[cell].max(), b[cell].max())
                weighted = (weighted.0 + SIMD2<Double>(position) * mass, weighted.1 + mass)
                for dy in -1...1 {
                    for dx in -1...1 {
                        let (x, y) = (position.x + dx, position.y + dy)
                        guard (0..<width).contains(x), (0..<height).contains(y) else { continue }
                        let next = y * width + x
                        if member[next] && !seen[next] {
                            seen[next] = true
                            stack.append(next)
                        }
                    }
                }
            }
            light.centroid = weighted.1 > 0 ? weighted.0 / weighted.1 : SIMD2<Double>(light.lower &+ light.upper) / 2
            lights.append(light)
        }
        return lights
    }

    /// A bottom-row-first plane in the map's order, top row first.
    static func topRowFirst(_ plane: HighlightEnergyMap.Plane) -> [SIMD3<Double>] {
        (0..<plane.height).flatMap { row in
            let y = plane.height - 1 - row
            return plane.values[y * plane.width..<(y + 1) * plane.width]
        }
    }
}

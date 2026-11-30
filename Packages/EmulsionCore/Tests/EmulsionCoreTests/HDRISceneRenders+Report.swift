import Foundation
import simd

@testable import EmulsionCore
@testable import EmulsionFixtures

/// The clipped regions of a view, their rims, and the report against the owner's film (docs/FILM-THEORY.md §6.1).
extension HDRISceneRenders {
    /// A pixel is clipped at this share of the clip, as the estimate counts it whole (`Halation.highlightEnergyFullShare`).
    static let maskShare = Halation.highlightEnergyFullShare
    /// Regions under this many pixels are specks, not sources: dropped and counted.
    static let minimumArea = 4
    /// Ring pixels whose captured light is over this share of the clip are not measured (they are lit, not rim), as in
    /// `MeasuredHalationOutcomeTests`.
    static let brightShare = 0.5
    /// How far out a region's ring is collected, and where its peak is looked for (mm on the film from its edge).
    static let reachMillimetres = 0.7
    static let peakWindowMillimetres = 0.5
    /// A rim over this many codes counts as visible; under `goneCodes` it is gone.
    static let visibleCodes = 4.0
    static let goneCodes = 2.0
    static let lampTargetCodes = 67.0

    enum Kind: String, CaseIterable {
        case nightLamp = "night compact lamp"
        case nightTube = "night tube/sign"
        case nightBarely = "night barely clipped"
        case nightOther = "night other"
        case daylightExtended = "daylight sky/extended"
        case daylightSmall = "daylight small"
    }

    struct ClippedRegion {
        let area: Int
        let radiusMillimetres: Double
        let trueStops: Double
        let mapStops: Double
        let kind: Kind
        /// Centre of the bounding box, pixels, top row first.
        let center: (x: Int, y: Int)
        let pixels: [Int]
        /// Ring pixels (index, distance bin from the edge) that are nearer this region than any other clipped pixel.
        var ring: [(pixel: Int, bin: Int)] = []

        /// Night regions of an ordinary lantern's size and energy.
        var isLantern: Bool {
            kind != .daylightExtended && kind != .daylightSmall && (0.15...0.6).contains(radiusMillimetres) && (5...9).contains(trueStops)
        }
    }

    struct Rim {
        let peak: Double
        /// Median red excess inside the clipped region itself (a white core should get none).
        let core: Double
        let halfWidth: Double?
        let gone: Double?
    }

    struct RegionResult {
        let view: String
        let look: String
        let region: ClippedRegion
        let plain: Rim
        let estimate: Rim
        let measured: [Rim]
        var measuredAtLook: Rim { measured[HDRISceneRenders.lookReturnIndex] }
    }

    /// 8-connected components of the main frame's clipped mask that lost light (truth over the clip), classified, each
    /// with its ring: the unlit pixels within `reachMillimetres` whose nearest clipped pixel is in it.
    struct ClippedRegions {
        let width: Int
        let height: Int
        let regions: [ClippedRegion]
        let droppedSpecks: Int
        private let millimetresPerPixel: Double

        init(capture: HighlightCapture, truth: [SIMD3<Float>], width: Int, height: Int, isNight: Bool) {
            self.width = width
            self.height = height
            let clip = HighlightTruthScenes.clipLevel
            let mm = Halation.millimetresPerPixel(longEdge: Double(max(width, height)))
            millimetresPerPixel = mm
            let mask = capture.main.map { Double($0.max()) >= maskShare * clip }
            var label = [Int](repeating: -1, count: mask.count)
            var regions: [ClippedRegion] = []
            var dropped = 0
            var stack: [Int] = []
            for seed in mask.indices where mask[seed] && label[seed] == -1 {
                var pixels: [Int] = []
                label[seed] = -2
                stack.append(seed)
                while let p = stack.popLast() {
                    pixels.append(p)
                    let (x, y) = (p % width, p / width)
                    for dy in -1...1 {
                        for dx in -1...1 {
                            let (nx, ny) = (x + dx, y + dy)
                            guard nx >= 0, ny >= 0, nx < width, ny < height else { continue }
                            let n = ny * width + nx
                            if mask[n] && label[n] == -1 {
                                label[n] = -2
                                stack.append(n)
                            }
                        }
                    }
                }
                let trueMax = pixels.map { Double(truth[$0].max()) }
                guard pixels.count >= minimumArea, trueMax.contains(where: { $0 >= clip }) else {
                    if pixels.count < minimumArea && trueMax.contains(where: { $0 >= clip }) { dropped += 1 }
                    for p in pixels { label[p] = -3 }
                    continue
                }
                for p in pixels { label[p] = regions.count }
                regions.append(Self.region(pixels, trueMax: trueMax, capture: capture, width: width, mm: mm, isNight: isNight))
            }
            let (distanceSquared, nearest) = Self.nearestFeature(mask, width: width, height: height)
            let reach = HDRISceneRenders.reachMillimetres / mm
            for p in mask.indices where !mask[p] && Double(capture.main[p].max()) < brightShare * clip {
                let d = distanceSquared[p].squareRoot()
                guard nearest[p] >= 0, d <= reach else { continue }
                let owner = label[nearest[p]]
                guard owner >= 0 else { continue }
                regions[owner].ring.append((p, Int((d - 0.5) * mm / HalationRim.binMillimetres)))
            }
            self.regions = regions
            droppedSpecks = dropped
        }

        private static func region(
            _ pixels: [Int], trueMax: [Double], capture: HighlightCapture, width: Int, mm: Double, isNight: Bool
        ) -> ClippedRegion {
            let clip = HighlightTruthScenes.clipLevel
            let xs = pixels.map { $0 % width }
            let ys = pixels.map { $0 / width }
            let (minX, maxX, minY, maxY) = (xs.min() ?? 0, xs.max() ?? 0, ys.min() ?? 0, ys.max() ?? 0)
            let (boxWidth, boxHeight) = (Double(maxX - minX + 1), Double(maxY - minY + 1))
            let aspect = max(boxWidth, boxHeight) / min(boxWidth, boxHeight)
            let trueStops = log2(trueMax.reduce(0, +) / trueMax.reduce(0) { $0 + min($1, clip) })
            // The map's energy over the region: the true light puts the cell's light q (relative to the clip level) where
            // the capture clipped, so its stops are log2(Σ max(clip·q, c) / Σ c), on the brightest channel, c the
            // captured light's.
            var (boosted, captured) = (0.0, 0.0)
            for (p, (x, y)) in zip(pixels, zip(xs, ys)) {
                let c = Double(capture.main[p].max())
                boosted += max(clip * capture.map.cell(atPixelX: x, y: y).light.max(), c)
                captured += c
            }
            let radius = (Double(pixels.count) / .pi).squareRoot() * mm
            let share = Double(pixels.count) / Double(capture.main.count)
            let kind: Kind =
                switch (isNight, trueStops, aspect, radius) {
                case (true, ..<1.5, _, _): .nightBarely
                case (true, _, 4..., _): .nightTube
                case (true, 5..., _, ..<0.3): .nightLamp
                case (true, _, _, _): .nightOther
                case (false, _, _, _) where share >= 0.01: .daylightExtended
                default: .daylightSmall
                }
            return ClippedRegion(
                area: pixels.count, radiusMillimetres: radius, trueStops: trueStops, mapStops: log2(boosted / captured), kind: kind,
                center: ((minX + maxX) / 2, (minY + maxY) / 2), pixels: pixels)
        }

        /// Each region's rim: the median red excess (`on` over `off`) per `HalationRim.binMillimetres` bin from its edge;
        /// the peak within `peakWindowMillimetres`, where it falls under half the peak beyond it, and under `goneCodes`.
        func rims(_ on: HDRISceneRenders.Redness, over off: HDRISceneRenders.Redness) -> [Rim] {
            let binCount = Int((HDRISceneRenders.reachMillimetres / HalationRim.binMillimetres).rounded(.up)) + 1
            let window = Int(HDRISceneRenders.peakWindowMillimetres / HalationRim.binMillimetres)
            return regions.map { region in
                var bins = [[Double]](repeating: [], count: binCount)
                for (p, bin) in region.ring where bin < binCount { bins[bin].append(on.values[p] - off.values[p]) }
                let core = median(region.pixels.map { on.values[$0] - off.values[$0] })
                let medians: [Double?] = bins.map { $0.isEmpty ? nil : $0.sorted()[$0.count / 2] }
                let candidates = medians.prefix(window).enumerated().compactMap { i, v in v.map { (i, $0) } }
                guard let (peakBin, peak) = candidates.max(by: { $0.1 < $1.1 }) else {
                    return Rim(peak: 0, core: core, halfWidth: nil, gone: nil)
                }
                func fall(under level: Double) -> Double? {
                    medians.indices.dropFirst(peakBin).first { (medians[$0] ?? .infinity) < level }.map {
                        Double($0) * HalationRim.binMillimetres
                    }
                }
                return Rim(peak: peak, core: core, halfWidth: fall(under: peak / 2), gone: peak > goneCodes ? fall(under: goneCodes) : nil)
            }
        }

        /// Exact squared distance from every pixel to the nearest `feature` pixel and that pixel's index (−1 if none),
        /// by Felzenszwalb and Huttenlocher's two-pass lower envelope of parabolas (Theory of Computing 8, 2012).
        static func nearestFeature(_ feature: [Bool], width: Int, height: Int) -> (distanceSquared: [Double], nearest: [Int]) {
            let far = 1e20
            var columnRow = [Int](repeating: -1, count: feature.count)
            for x in 0..<width {
                var last = -1
                for y in 0..<height {
                    if feature[y * width + x] { last = y }
                    columnRow[y * width + x] = last
                }
                var next = -1
                for y in stride(from: height - 1, through: 0, by: -1) {
                    if feature[y * width + x] { next = y }
                    let above = columnRow[y * width + x]
                    if next >= 0 && (above < 0 || next - y < y - above) { columnRow[y * width + x] = next }
                }
            }
            var distanceSquared = [Double](repeating: far, count: feature.count)
            var nearest = [Int](repeating: -1, count: feature.count)
            var v = [Int](repeating: 0, count: width)
            var z = [Double](repeating: 0, count: width + 1)
            var f = [Double](repeating: far, count: width)
            for y in 0..<height {
                for x in 0..<width {
                    let row = columnRow[y * width + x]
                    f[x] = row < 0 ? far : Double((row - y) * (row - y))
                }
                var k = 0
                v[0] = 0
                z[0] = -.infinity
                z[1] = .infinity
                for q in 1..<width {
                    func intersection(_ r: Int) -> Double {
                        ((f[q] + Double(q * q)) - (f[r] + Double(r * r))) / Double(2 * q - 2 * r)
                    }
                    var s = intersection(v[k])
                    while s <= z[k] {
                        k -= 1
                        s = intersection(v[k])
                    }
                    k += 1
                    v[k] = q
                    z[k] = s
                    z[k + 1] = .infinity
                }
                k = 0
                for q in 0..<width {
                    while z[k + 1] < Double(q) { k += 1 }
                    let source = v[k]
                    let row = columnRow[y * width + source]
                    guard row >= 0 else { continue }
                    distanceSquared[y * width + q] = Double((q - source) * (q - source)) + f[source]
                    nearest[y * width + q] = row * width + source
                }
            }
            return (distanceSquared, nearest)
        }
    }

    // MARK: - Report

    static func percentile(_ values: [Double], _ q: Double) -> Double {
        guard !values.isEmpty else { return .nan }
        let sorted = values.sorted()
        let position = q / 100 * Double(sorted.count - 1)
        let (lower, upper) = (Int(position.rounded(.down)), Int(position.rounded(.up)))
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    static func median(_ values: [Double]) -> Double { percentile(values, 50) }

    private static func millimetres(_ value: Double) -> String { value.isNaN ? "  –  " : String(format: "%.3f", value) }

    static func report(_ results: [RegionResult]) -> [String] {
        var lines: [String] = []
        let returns = measuredReturns.map { String(format: "%.4g", $0) }.joined(separator: " ")
        for (look, adjustments) in looks {
            let ofLook = results.filter { $0.look == look }
            lines.append(
                "== \(look) (halation \(adjustments.halation), estimate \(adjustments.highlightEnergyStops) stops), rims in codes: "
                    + "n | estimate p10/p50/p90 | measured p10/p50/p90 | plain p50 | half-width p50 est/meas | gone<2 p50 est/meas "
                    + "| visible >4 est/meas | true stops p50 | map stops p50 | core red p50/p90 est, meas")
            for kind in Kind.allCases {
                let group = ofLook.filter { $0.region.kind == kind }
                guard !group.isEmpty else {
                    lines.append("  \(kind.rawValue): 0")
                    continue
                }
                let estimate = group.map(\.estimate.peak)
                let measured = group.map(\.measuredAtLook.peak)
                func share(_ v: [Double]) -> Double { 100 * Double(v.filter { $0 > visibleCodes }.count) / Double(v.count) }
                func widths(_ rims: [Rim], _ key: KeyPath<Rim, Double?>) -> Double { median(rims.compactMap { $0[keyPath: key] }) }
                lines.append(
                    String(
                        format:
                            "  %-22@ %4d | %5.1f %5.1f %5.1f | %5.1f %5.1f %5.1f | %5.1f | %@ %@ | %@ %@ | %3.0f%% %3.0f%% | %5.2f | %5.2f | %4.1f %4.1f, %4.1f %4.1f",
                        kind.rawValue.padding(toLength: 22, withPad: " ", startingAt: 0), group.count, percentile(estimate, 10),
                        median(estimate), percentile(estimate, 90), percentile(measured, 10), median(measured), percentile(measured, 90),
                        median(group.map(\.plain.peak)), millimetres(widths(group.map(\.estimate), \.halfWidth)),
                        millimetres(widths(group.map(\.measuredAtLook), \.halfWidth)), millimetres(widths(group.map(\.estimate), \.gone)),
                        millimetres(widths(group.map(\.measuredAtLook), \.gone)), share(estimate), share(measured),
                        median(group.map(\.region.trueStops)), median(group.map(\.region.mapStops)),
                        median(group.map(\.estimate.core)), percentile(group.map(\.estimate.core), 90),
                        median(group.map(\.measuredAtLook.core)), percentile(group.map(\.measuredAtLook.core), 90)))
                if kind == .nightLamp {
                    lines.append("    film (51 lamps): peak 67 (39–90) | half-width 0.28–0.31 | gone 0.45–0.55")
                } else if kind == .nightTube {
                    lines.append("    film (tubes, look-only): peak 104–119 | half-width 0.28–0.31 | gone 0.45–0.55")
                }
            }
            let lanterns = ofLook.filter { $0.region.isLantern && $0.estimate.peak >= 1 }
            let ratios = lanterns.map { $0.measuredAtLook.peak / $0.estimate.peak }
            lines.append(
                String(
                    format: "  ordinary lanterns (night, radius 0.15–0.6 mm, 5–9 true stops): n %d, measured/estimate median %.2f "
                        + "(p10 %.2f, p90 %.2f), within ±30%%: %.0f%%",
                    ratios.count, median(ratios), percentile(ratios, 10), percentile(ratios, 90),
                    100 * Double(ratios.filter { (0.7...1.3).contains($0) }.count) / Double(max(ratios.count, 1))))
            lines.append("  measured path (true light), k_max \(returns): median rim | visible share | core red p50")
            for kind in Kind.allCases {
                let group = ofLook.filter { $0.region.kind == kind }
                guard !group.isEmpty else { continue }
                let cells = measuredReturns.indices.map { i in
                    let peaks = group.map { $0.measured[i].peak }
                    return String(
                        format: "%6.1f %3.0f%% %5.1f", median(peaks),
                        100 * Double(peaks.filter { $0 > visibleCodes }.count) / Double(peaks.count),
                        median(group.map { $0.measured[i].core }))
                }
                lines.append("    \(kind.rawValue.padding(toLength: 22, withPad: " ", startingAt: 0)) " + cells.joined(separator: " |"))
            }
            let lampMedians = measuredReturns.indices.map { i in
                median(ofLook.filter { $0.region.kind == .nightLamp }.map { $0.measured[i].peak })
            }
            lines.append("  " + Self.returnForTarget(lampMedians, adjustments: adjustments))
            lines.append("")
        }
        lines.append(
            "Visible rims (> \(visibleCodes) codes at k_max \(measuredReturns[lookReturnIndex]), Night Glow) in daylight views and "
                + "barely clipped night regions: view | kind | centre x, y (px, top row first) | area px | true stops | rim est/meas")
        for result in visibleRims(results) {
            let r = result.region
            lines.append(
                String(
                    format: "  %@ | %@ | %d, %d | %d | %.2f | %.1f / %.1f", result.view, r.kind.rawValue, r.center.x, r.center.y, r.area,
                    r.trueStops, result.estimate.peak, result.measuredAtLook.peak))
        }
        return lines
    }

    /// Night Glow's regions in daylight views or barely clipped at night whose measured rim (the engine's return) is
    /// visible, largest first.
    static func visibleRims(_ results: [RegionResult]) -> [RegionResult] {
        results.filter { result in
            result.look == looks[0].name && result.measuredAtLook.peak > visibleCodes
                && [.daylightExtended, .daylightSmall, .nightBarely].contains(result.region.kind)
        }
        .sorted { $0.measuredAtLook.peak > $1.measuredAtLook.peak }
    }

    /// The return constant at which the lamps' median rim reaches `lampTargetCodes`, interpolated in log k.
    private static func returnForTarget(_ medians: [Double], adjustments: Adjustments) -> String {
        for i in 1..<max(medians.count, 1) where (medians[i - 1] - lampTargetCodes) * (medians[i] - lampTargetCodes) <= 0 {
            let t = (lampTargetCodes - medians[i - 1]) / (medians[i] - medians[i - 1])
            let k = exp(log(measuredReturns[i - 1]) + t * (log(measuredReturns[i]) - log(measuredReturns[i - 1])))
            return String(
                format: "lamp median hits %.0f codes at k_max %.4f: k_red %.5f", lampTargetCodes, k,
                adjustments.halation * k * adjustments.backing.returnFraction)
        }
        return String(format: "lamp median does not reach %.0f codes within the returns swept (%@)", lampTargetCodes, medians.description)
    }
}

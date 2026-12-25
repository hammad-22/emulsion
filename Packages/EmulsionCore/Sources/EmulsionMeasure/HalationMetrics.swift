import Foundation
import simd

/// Whole-frame halation rim metrics around detected clipped sources.
///
/// Distances are defined as for the film's rims (`docs/FILM-THEORY.md` §6.1, `HalationRim` in the engine tests):
/// red excess `E = R − (G + B)/2` in Display P3 codes against distance from each clipped source's edge in mm.
/// Uses a linear-time exact 2D Euclidean distance transform with Voronoi nearest-source ownership so nearby
/// lamps never contaminate each other's outer or background annuli.
struct HalationMetrics: Codable, Sendable, Equatable {
    /// Display-code luma threshold identifying clipped bright sources.
    static let clipThreshold = 245.0
    /// Bright pixels down to this luma join a source's clipped ones when its size is judged, so a grainy sky just under
    /// the clip is one large area and not many small lamps.
    static let connectingThreshold = 225.0
    /// Minimum peak red excess (display codes above local background) to classify a source as haloed.
    static let haloThreshold = 10.0
    /// Radial bin width (mm on film), matching `HalationRim.binMillimetres`.
    static let binMillimetres = 0.025
    /// Maximum radial reach measured outside each clipped source's edge (mm).
    static let maxReachMillimetres = 1.2
    /// Maximum distance from the source edge searched for the rim peak (mm).
    private static let peakSearchMaxMillimetres = 0.6
    /// Outer annulus (mm) used to estimate local background red excess.
    private static let backgroundInnerMillimetres = 0.85
    /// Minimum connected-component pixel count to avoid single-pixel noise spikes.
    private static let minimumSourcePixels = 4
    /// Least share of a bright area that is clipped in a lamp; a pale wall with grain has a few clipped specks instead.
    private static let minimumClippedShare = 0.05
    /// Maximum fraction of frame area a single source may occupy (excludes bright skies).
    private static let maximumSourceAreaFraction = 0.05
    /// Fewest pixels in the outer annulus for a background, and in a bin for a peak.
    private static let minimumBackgroundPixels = 30
    private static let minimumPeakPixels = 8
    /// A peak must stand this many standard errors of its bin's median over the background.
    private static let peakStandardErrors = 4.0
    /// Directions around a source whose medians are compared for that error: grain clumps span several pixels, so the
    /// pixel count alone makes it too small.
    private static let sectorCount = 8
    /// Marks clipped areas too large to be a lamp: they keep the pixels nearest them, so a sky's glow is not a lamp's rim.
    private static let excludedOwner = Int32.max

    /// The rim of one haloed source.
    struct Rim: Codable, Sendable, Equatable {
        /// Peak red excess, in display codes above the local background.
        let peakRedExcess: Double
        /// Start of the peak's bin, in mm from the source's edge.
        let peakAtMillimetres: Double
        /// HSV hue of the mean color at the peak (0° red, 30° orange).
        let hueDegrees: Double?
        /// Red excess above the background per bin from the edge out; nil for a bin without pixels of this source's own.
        let profile: [Double?]
    }

    let detectedSourceCount: Int
    /// Sources with enough background of their own to be judged.
    let measuredSourceCount: Int
    /// One rim per haloed source.
    let rims: [Rim]

    var haloedSourceCount: Int { rims.count }

    static func measure(_ frame: MeasuredFrame) -> HalationMetrics {
        let w = frame.width
        let h = frame.height
        let pixelCount = w * h
        let mm = frame.millimetresPerPixel
        let maxPixels = max(minimumSourcePixels, Int(Double(pixelCount) * maximumSourceAreaFraction))

        let lumas = frame.codes.map(MeasuredFrame.luma)
        // 4-connected areas of bright pixels; those holding a lamp's worth of clipped ones are sources 0..<sourceCount.
        var visited = [Bool](repeating: false, count: pixelCount)
        var sourceID = [Int32](repeating: -1, count: pixelCount)
        var sourceCount = 0
        var centers: [SIMD2<Double>] = []
        var stack: [Int] = []
        for start in 0..<pixelCount where lumas[start] >= connectingThreshold && !visited[start] {
            visited[start] = true
            stack.append(start)
            var area: [Int] = []
            while let i = stack.popLast() {
                area.append(i)
                let x = i % w
                for (next, inFrame) in [(i - 1, x > 0), (i + 1, x + 1 < w), (i - w, i >= w), (i + w, i + w < pixelCount)]
                where inFrame && lumas[next] >= connectingThreshold && !visited[next] {
                    visited[next] = true
                    stack.append(next)
                }
            }
            if area.count > maxPixels {
                for i in area { sourceID[i] = excludedOwner }
                continue
            }
            let clipped = area.filter { lumas[$0] >= clipThreshold }
            guard Double(clipped.count) >= minimumClippedShare * Double(area.count), hasClippedCore(clipped, width: w) else { continue }
            for i in clipped { sourceID[i] = Int32(sourceCount) }
            let sum = clipped.reduce(into: SIMD2<Double>.zero) { $0 += SIMD2(Double($1 % w), Double($1 / w)) }
            centers.append(sum / Double(clipped.count))
            sourceCount += 1
        }

        guard sourceCount > 0 else {
            return HalationMetrics(detectedSourceCount: 0, measuredSourceCount: 0, rims: [])
        }

        // Exact O(w * h) 2D Euclidean distance transform + nearest-source Voronoi ID (Felzenszwalb & Huttenlocher 2012).
        let (distSq, nearestOwner) = euclideanDistanceTransformWithOwners(width: w, height: h, sourceID: sourceID)

        let binCount = Int(maxReachMillimetres / binMillimetres)
        let bgStartBin = min(binCount - 1, Int(backgroundInnerMillimetres / binMillimetres))
        let searchSpan = min(binCount, max(1, Int(peakSearchMaxMillimetres / binMillimetres)))

        var perSourceBinExcess = Array(repeating: [[Double]](repeating: [], count: binCount), count: sourceCount)
        var perSourceBinSectors = Array(repeating: [[UInt8]](repeating: [], count: binCount), count: sourceCount)
        var perSourceBinColors = Array(repeating: [SIMD3<Double>](repeating: .zero, count: binCount), count: sourceCount)

        for idx in 0..<pixelCount {
            if lumas[idx] >= clipThreshold { continue }
            let owner = Int(nearestOwner[idx])
            guard owner >= 0, owner < sourceCount else { continue }
            let d2 = distSq[idx]
            let distMm = (d2.squareRoot() - 0.5) * mm
            guard distMm >= 0, distMm < maxReachMillimetres else { continue }
            let bin = Int(distMm / binMillimetres)
            guard bin >= 0, bin < binCount else { continue }
            let c = frame.codes[idx]
            perSourceBinExcess[owner][bin].append(redExcess(c))
            guard bin < searchSpan || bin >= bgStartBin else { continue }
            let offset = SIMD2(Double(idx % w), Double(idx / w)) - centers[owner]
            let turn = atan2(offset.y, offset.x) / (2 * .pi) + 0.5
            perSourceBinSectors[owner][bin].append(UInt8(min(sectorCount - 1, Int(turn * Double(sectorCount)))))
            perSourceBinColors[owner][bin] += c
        }

        var rims: [Rim] = []
        var measuredSourceCount = 0
        for owner in 0..<sourceCount {
            let bins = perSourceBinExcess[owner]
            let outer = bins[bgStartBin...].flatMap { $0 }
            guard outer.count >= minimumBackgroundPixels, let background = outer.median else { continue }
            measuredSourceCount += 1
            let noise = robustDeviation(outer, around: background)
            let outerSectors = perSourceBinSectors[owner][bgStartBin...].flatMap { $0 }
            let backgrounds = sectorMedians(outer, sectors: outerSectors, minimumPixels: minimumPeakPixels).map { $0 ?? background }
            let profile = bins.map { $0.median.map { $0 - background } }

            let candidates = (0..<searchSpan).compactMap { bin -> (bin: Int, value: Double)? in
                let count = bins[bin].count
                guard count >= minimumPeakPixels, let value = profile[bin] else { return nil }
                guard value >= haloThreshold else { return nil }
                let own = robustDeviation(bins[bin], around: value + background)
                let standardError = max(
                    1.2533 * max(noise, own) / Double(count).squareRoot(),
                    sectorStandardError(bins[bin], sectors: perSourceBinSectors[owner][bin], backgrounds: backgrounds))
                return value >= peakStandardErrors * standardError ? (bin, value) : nil
            }
            guard let peak = candidates.max(by: { $0.value < $1.value }) else { continue }
            rims.append(
                Rim(
                    peakRedExcess: peak.value, peakAtMillimetres: Double(peak.bin) * binMillimetres,
                    hueDegrees: HueStatistics.degrees(perSourceBinColors[owner][peak.bin]), profile: profile))
        }
        return HalationMetrics(detectedSourceCount: sourceCount, measuredSourceCount: measuredSourceCount, rims: rims)
    }

    /// Normal noise: σ ≈ 1.4826 × the median absolute deviation (and a median's standard error ≈ 1.2533 σ/√n).
    private static func robustDeviation(_ values: [Double], around center: Double) -> Double {
        1.4826 * (values.map { abs($0 - center) }.median ?? 0)
    }

    private static func sectorMedians(_ values: [Double], sectors: [UInt8], minimumPixels: Int = 1) -> [Double?] {
        (0..<sectorCount).map { sector in
            let own = zip(values, sectors).filter { $0.1 == sector }.map(\.0)
            return own.count >= minimumPixels ? own.median : nil
        }
    }

    /// Standard error of a ring's level from how much its directions disagree, each over its own background, since a lamp
    /// can stand between a blue sky and a warm wall; 0 when only one direction has pixels.
    private static func sectorStandardError(_ values: [Double], sectors: [UInt8], backgrounds: [Double]) -> Double {
        let medians = zip(sectorMedians(values, sectors: sectors), backgrounds).compactMap { median, background in
            median.map { $0 - background }
        }
        guard medians.count > 1, let mean = medians.mean else { return 0 }
        let count = Double(medians.count)
        return (medians.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (count - 1) / count).squareRoot()
    }

    /// Whether at least `minimumSourcePixels` of `clipped` touch, so scattered grain peaks don't make a lamp.
    private static func hasClippedCore(_ clipped: [Int], width: Int) -> Bool {
        var remaining = Set(clipped)
        while let start = remaining.popFirst() {
            var stack = [start]
            var count = 0
            while let i = stack.popLast() {
                count += 1
                if count >= minimumSourcePixels { return true }
                let x = i % width
                for (next, inRow) in [(i - 1, x > 0), (i + 1, x + 1 < width), (i - width, true), (i + width, true)]
                where inRow && remaining.remove(next) != nil {
                    stack.append(next)
                }
            }
        }
        return false
    }

    /// The median over `rims` of each profile as a share of its peak; nil in bins fewer than half of the rims reach.
    static func medianProfile(_ rims: [Rim]) -> [Double?] {
        guard let binCount = rims.first?.profile.count else { return [] }
        return (0..<binCount).map { bin in
            let shares = rims.compactMap { rim in rim.profile[bin].map { $0 / rim.peakRedExcess } }
            return 2 * shares.count >= rims.count ? shares.median : nil
        }
    }

    /// Start (mm) of the first bin past the peak where `profile` falls under `share` of its peak and stays there for the
    /// next bin; nil if it doesn't within reach.
    static func fall(_ profile: [Double?], under share: Double) -> Double? {
        let bins = profile.enumerated().compactMap { bin, value in value.map { (bin: bin, value: $0) } }
        guard let peak = bins.indices.max(by: { bins[$0].value < bins[$1].value }) else { return nil }
        let limit = share * bins[peak].value
        return bins.indices.dropLast().first { $0 > peak && bins[$0].value < limit && bins[$0 + 1].value < limit }
            .map { Double(bins[$0].bin) * binMillimetres }
    }

    static func redExcess(_ c: SIMD3<Double>) -> Double {
        c.x - 0.5 * (c.y + c.z)
    }

    /// Exact O(width * height) 2D squared Euclidean distance transform with nearest-source owner propagation
    /// (Felzenszwalb & Huttenlocher 2012, "Distance Transforms of Sampled Functions").
    private static func euclideanDistanceTransformWithOwners(
        width: Int, height: Int, sourceID: [Int32]
    ) -> (distSq: [Double], owner: [Int32]) {
        var distance = sourceID.map { $0 >= 0 ? 0 : unreached }
        var owner = sourceID

        /// Transforms each line in place: `lineStep` apart, with pixels `step` apart.
        func sweep(lines: Int, lineStep: Int, length: Int, step: Int) {
            var line = [Double](repeating: 0, count: length)
            var lineOwner = [Int32](repeating: 0, count: length)
            var transformed = line
            var transformedOwner = lineOwner
            var v = [Int](repeating: 0, count: length)
            var z = [Double](repeating: 0, count: length + 1)
            for start in stride(from: 0, to: lines * lineStep, by: lineStep) {
                for i in 0..<length {
                    line[i] = distance[start + i * step]
                    lineOwner[i] = owner[start + i * step]
                }
                dt1D(f: line, fOwner: lineOwner, n: length, v: &v, z: &z, outD: &transformed, outOwner: &transformedOwner)
                for i in 0..<length {
                    distance[start + i * step] = transformed[i]
                    owner[start + i * step] = transformedOwner[i]
                }
            }
        }
        sweep(lines: width, lineStep: 1, length: height, step: width)
        sweep(lines: height, lineStep: width, length: width, step: 1)
        return (distance, owner)
    }

    /// Squared distance of a pixel no source reaches.
    private static let unreached = 1e20

    private static func dt1D(
        f: [Double], fOwner: [Int32], n: Int,
        v: inout [Int], z: inout [Double],
        outD: inout [Double], outOwner: inout [Int32]
    ) {
        var k = -1
        for q in 0..<n {
            if f[q] >= unreached * 0.5 { continue }
            if k < 0 {
                k = 0
                v[0] = q
                z[0] = -.infinity
                z[1] = .infinity
                continue
            }
            func crossing(_ p: Int) -> Double {
                let (qd, pd) = (Double(q), Double(p))
                return ((f[q] + qd * qd) - (f[p] + pd * pd)) / (2.0 * (qd - pd))
            }
            // z[0] is −∞, so this stops at the first parabola at the latest.
            var s = crossing(v[k])
            while s <= z[k] {
                k -= 1
                s = crossing(v[k])
            }
            k += 1
            v[k] = q
            z[k] = s
            z[k + 1] = .infinity
        }

        guard k >= 0 else {
            for q in 0..<n {
                outD[q] = unreached
                outOwner[q] = -1
            }
            return
        }

        var idx = 0
        for q in 0..<n {
            while z[idx + 1] < Double(q) { idx += 1 }
            let vk = v[idx]
            let diff = Double(q - vk)
            outD[q] = diff * diff + f[vk]
            outOwner[q] = fOwner[vk]
        }
    }
}

import Foundation
import simd

/// Whole-frame halation rim metrics around detected clipped sources (MOV-175).
///
/// Mirrors the MOV-148 film-scan measurement definition (`docs/FILM-THEORY.md` §6.1):
/// red excess `E = R − (G + B)/2` in Display P3 codes against distance from each clipped source's edge in mm.
/// Uses a linear-time exact 2D Euclidean distance transform with Voronoi nearest-source ownership so nearby
/// lamps never contaminate each other's outer or background annuli.
public struct HalationMetrics: Codable, Sendable, Equatable {
    /// Display-code luma threshold identifying clipped bright sources.
    public static let defaultClipThreshold = 245.0
    /// Minimum peak red excess (display codes above local background) to classify a source as haloed.
    public static let defaultHaloThreshold = 10.0
    /// Radial bin width (mm on film), matching `HalationRim.binMillimetres`.
    public static let binMillimetres = 0.025
    /// Maximum radial reach measured outside each clipped source's edge (mm).
    public static let maxReachMillimetres = 1.2
    /// Maximum distance from the source edge searched for the rim peak (mm).
    private static let peakSearchMaxMillimetres = 0.6
    /// Outer annulus (mm) used to estimate local background red excess.
    private static let backgroundInnerMillimetres = 0.85
    /// Minimum connected-component pixel count to avoid single-pixel noise spikes.
    private static let minimumSourcePixels = 4
    /// Maximum fraction of frame area a single source may occupy (excludes bright skies).
    private static let maximumSourceAreaFraction = 0.05
    /// Minimum circular-mean resultant length for a well-defined rim hue.
    private static let minimumHueResultant = 1e-6

    public let detectedSourceCount: Int
    public let haloedSourceCount: Int
    public let unhaloedSourceCount: Int
    /// Median peak red excess (display codes above local background) across haloed sources; nil if none haloed.
    public let medianPeakRedExcess: Double?
    /// Median distance (mm, bin center) from source edge where peak red excess occurs.
    public let medianPeakAtMillimetres: Double?
    /// Median half-width (mm, bin center) where red excess falls below 50% of peak.
    public let medianHalfWidthMillimetres: Double?
    /// Median extent (mm, bin center) where red excess falls below 5% of peak (halo gone).
    public let medianGoneMillimetres: Double?
    /// Mean rim hue angle (degrees, 0° = red, 30° = orange) at the peak bin across haloed sources.
    public let meanRimHueDegrees: Double?

    public static func measure(
        _ frame: MeasuredFrame,
        clipThreshold: Double = defaultClipThreshold,
        haloThreshold: Double = defaultHaloThreshold
    ) -> HalationMetrics {
        let w = frame.width
        let h = frame.height
        let pixelCount = w * h
        let mm = frame.millimetresPerPixel
        let maxPixels = max(minimumSourcePixels, Int(Double(pixelCount) * maximumSourceAreaFraction))

        var isClipped = [Bool](repeating: false, count: pixelCount)
        for i in 0..<pixelCount where MeasuredFrame.luma(frame.codes[i]) >= clipThreshold {
            isClipped[i] = true
        }

        // 4-connected components of clipped pixels; label valid sources 0..<sourceCount.
        var visited = [Bool](repeating: false, count: pixelCount)
        var sourceID = [Int32](repeating: -1, count: pixelCount)
        var sourceCount = 0
        var stack: [Int] = []

        for y in 0..<h {
            for x in 0..<w {
                let start = y * w + x
                guard isClipped[start], !visited[start] else { continue }
                visited[start] = true
                stack.append(start)
                var pixels: [Int] = []
                while let idx = stack.popLast() {
                    pixels.append(idx)
                    let py = idx / w
                    let px = idx - py * w
                    if px > 0 {
                        let n = idx - 1
                        if isClipped[n], !visited[n] {
                            visited[n] = true
                            stack.append(n)
                        }
                    }
                    if px + 1 < w {
                        let n = idx + 1
                        if isClipped[n], !visited[n] {
                            visited[n] = true
                            stack.append(n)
                        }
                    }
                    if py > 0 {
                        let n = idx - w
                        if isClipped[n], !visited[n] {
                            visited[n] = true
                            stack.append(n)
                        }
                    }
                    if py + 1 < h {
                        let n = idx + w
                        if isClipped[n], !visited[n] {
                            visited[n] = true
                            stack.append(n)
                        }
                    }
                }
                if pixels.count >= minimumSourcePixels, pixels.count <= maxPixels {
                    let id = Int32(sourceCount)
                    for idx in pixels { sourceID[idx] = id }
                    sourceCount += 1
                }
            }
        }

        guard sourceCount > 0 else {
            return HalationMetrics(
                detectedSourceCount: 0, haloedSourceCount: 0, unhaloedSourceCount: 0,
                medianPeakRedExcess: nil, medianPeakAtMillimetres: nil,
                medianHalfWidthMillimetres: nil, medianGoneMillimetres: nil, meanRimHueDegrees: nil)
        }

        // Exact O(w * h) 2D Euclidean distance transform + nearest-source Voronoi ID (Felzenszwalb & Huttenlocher 2012).
        let (distSq, nearestOwner) = euclideanDistanceTransformWithOwners(width: w, height: h, sourceID: sourceID)

        let binCount = Int(maxReachMillimetres / binMillimetres)
        let bgStartBin = min(binCount - 1, Int(backgroundInnerMillimetres / binMillimetres))
        let searchSpan = min(binCount, max(1, Int(peakSearchMaxMillimetres / binMillimetres)))

        var perSourceBinExcess = Array(repeating: [[Double]](repeating: [], count: binCount), count: sourceCount)
        var perSourceBinColors = Array(repeating: [SIMD3<Double>](repeating: .zero, count: binCount), count: sourceCount)
        var perSourceBinCounts = Array(repeating: [Int](repeating: 0, count: binCount), count: sourceCount)

        for idx in 0..<pixelCount {
            if isClipped[idx] { continue }
            let owner = Int(nearestOwner[idx])
            guard owner >= 0, owner < sourceCount else { continue }
            let d2 = distSq[idx]
            guard d2.isFinite, d2 > 0 else { continue }
            let distMm = (d2.squareRoot() - 0.5) * mm
            guard distMm >= 0, distMm < maxReachMillimetres else { continue }
            let bin = Int(distMm / binMillimetres)
            guard bin >= 0, bin < binCount else { continue }
            let c = frame.codes[idx]
            perSourceBinExcess[owner][bin].append(redExcess(c))
            perSourceBinColors[owner][bin] += c
            perSourceBinCounts[owner][bin] += 1
        }

        var peaks: [Double] = []
        var peakAts: [Double] = []
        var halfWidths: [Double] = []
        var gones: [Double] = []
        var hueSinSum = 0.0
        var hueCosSum = 0.0
        var hueCount = 0

        for owner in 0..<sourceCount {
            let binExcess = perSourceBinExcess[owner]
            let rawMedians: [Double?] = binExcess.map { $0.isEmpty ? nil : GrainMetrics.median($0) }
            let bgValues = (bgStartBin..<binCount).flatMap { binExcess[$0] }
            let background = bgValues.isEmpty ? 0.0 : GrainMetrics.median(bgValues)
            let profile: [Double?] = rawMedians.map { $0.map { $0 - background } }

            let populatedSearch = (0..<searchSpan).compactMap { idx -> (Int, Double)? in
                guard let value = profile[idx] else { return nil }
                return (idx, value)
            }
            guard let (peakIndex, peak) = populatedSearch.max(by: { $0.1 < $1.1 }) else { continue }
            guard peak >= haloThreshold else { continue }

            peaks.append(peak)
            peakAts.append((Double(peakIndex) + 0.5) * binMillimetres)
            if let halfIdx = (peakIndex..<binCount).first(where: { idx in
                guard let v = profile[idx] else { return false }
                return v < 0.5 * peak
            }) {
                halfWidths.append((Double(halfIdx) + 0.5) * binMillimetres)
            }
            if let goneIdx = (peakIndex..<binCount).first(where: { idx in
                guard let v = profile[idx] else { return false }
                return v < 0.05 * peak
            }) {
                gones.append((Double(goneIdx) + 0.5) * binMillimetres)
            }
            let count = perSourceBinCounts[owner][peakIndex]
            if count > 0 {
                let meanColor = perSourceBinColors[owner][peakIndex] / Double(count)
                if let hue = ToneColorMetrics.hueDegrees(meanColor) {
                    let rad = hue * .pi / 180.0
                    hueSinSum += sin(rad)
                    hueCosSum += cos(rad)
                    hueCount += 1
                }
            }
        }

        let haloed = peaks.count
        var normalizedHue: Double?
        if hueCount > 0 {
            let meanSin = hueSinSum / Double(hueCount)
            let meanCos = hueCosSum / Double(hueCount)
            if hypot(meanSin, meanCos) > minimumHueResultant {
                let deg = atan2(meanSin, meanCos) * 180.0 / .pi
                normalizedHue = deg < 0 ? deg + 360.0 : deg
            }
        }

        return HalationMetrics(
            detectedSourceCount: sourceCount,
            haloedSourceCount: haloed,
            unhaloedSourceCount: sourceCount - haloed,
            medianPeakRedExcess: haloed > 0 ? GrainMetrics.median(peaks) : nil,
            medianPeakAtMillimetres: haloed > 0 ? GrainMetrics.median(peakAts) : nil,
            medianHalfWidthMillimetres: halfWidths.isEmpty ? nil : GrainMetrics.median(halfWidths),
            medianGoneMillimetres: gones.isEmpty ? nil : GrainMetrics.median(gones),
            meanRimHueDegrees: normalizedHue
        )
    }

    static func redExcess(_ c: SIMD3<Double>) -> Double {
        c.x - 0.5 * (c.y + c.z)
    }

    /// Exact O(width * height) 2D squared Euclidean distance transform with nearest-source owner propagation
    /// (Felzenszwalb & Huttenlocher 2012, "Distance Transforms of Sampled Functions").
    private static func euclideanDistanceTransformWithOwners(
        width: Int, height: Int, sourceID: [Int32]
    ) -> (distSq: [Double], owner: [Int32]) {
        let infinity = 1e20
        let count = width * height
        var colDist = [Double](repeating: infinity, count: count)
        var colOwner = [Int32](repeating: -1, count: count)

        // Pass 1: 1D EDT along each column.
        var f = [Double](repeating: infinity, count: height)
        var fOwner = [Int32](repeating: -1, count: height)
        var d = [Double](repeating: infinity, count: height)
        var dOwner = [Int32](repeating: -1, count: height)
        var v = [Int](repeating: 0, count: height)
        var z = [Double](repeating: 0, count: height + 1)

        for x in 0..<width {
            for y in 0..<height {
                let owner = sourceID[y * width + x]
                f[y] = owner >= 0 ? 0.0 : infinity
                fOwner[y] = owner
            }
            dt1D(f: f, fOwner: fOwner, n: height, v: &v, z: &z, outD: &d, outOwner: &dOwner)
            for y in 0..<height {
                colDist[y * width + x] = d[y]
                colOwner[y * width + x] = dOwner[y]
            }
        }

        // Pass 2: 1D EDT along each row.
        var finalDist = [Double](repeating: infinity, count: count)
        var finalOwner = [Int32](repeating: -1, count: count)
        var rf = [Double](repeating: infinity, count: width)
        var rfOwner = [Int32](repeating: -1, count: width)
        var rd = [Double](repeating: infinity, count: width)
        var rdOwner = [Int32](repeating: -1, count: width)
        var rv = [Int](repeating: 0, count: width)
        var rz = [Double](repeating: 0, count: width + 1)

        for y in 0..<height {
            let rowStart = y * width
            for x in 0..<width {
                rf[x] = colDist[rowStart + x]
                rfOwner[x] = colOwner[rowStart + x]
            }
            dt1D(f: rf, fOwner: rfOwner, n: width, v: &rv, z: &rz, outD: &rd, outOwner: &rdOwner)
            for x in 0..<width {
                finalDist[rowStart + x] = rd[x]
                finalOwner[rowStart + x] = rdOwner[x]
            }
        }
        return (finalDist, finalOwner)
    }

    private static func dt1D(
        f: [Double], fOwner: [Int32], n: Int,
        v: inout [Int], z: inout [Double],
        outD: inout [Double], outOwner: inout [Int32]
    ) {
        let infinity = 1e20
        var k = -1
        for q in 0..<n {
            if f[q] >= infinity * 0.5 { continue }
            if k < 0 {
                k = 0
                v[0] = q
                z[0] = -.infinity
                z[1] = .infinity
                continue
            }
            var s = 0.0
            while true {
                let vk = v[k]
                let qd = Double(q)
                let vkd = Double(vk)
                s = ((f[q] + qd * qd) - (f[vk] + vkd * vkd)) / (2.0 * (qd - vkd))
                if s <= z[k] {
                    k -= 1
                    if k < 0 { break }
                } else {
                    break
                }
            }
            k += 1
            v[k] = q
            z[k] = k == 0 ? -.infinity : s
            z[k + 1] = .infinity
        }

        guard k >= 0 else {
            for q in 0..<n {
                outD[q] = infinity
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

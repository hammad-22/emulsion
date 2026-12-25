import Accelerate
import Foundation
import simd

/// Whole-frame grain measurements: RMS by brightness zone, flat-patch noise power spectrum, skew, and color share (MOV-175).
public struct GrainMetrics: Codable, Sendable, Equatable {
    /// Tile side in pixels, a power of two for the FFT. On CC0 photos with known added grain 32 px tiles read 10% high and
    /// 64 px ones over 30%: larger tiles take in more of the scene (docs/MEASURING.md).
    public static let defaultTileSize = 32
    /// Floor of one 8-bit code (display-linear), so a few black pixels don't set a dark tile's density RMS.
    static let darkestLuminance = 1 / 255.0 / 12.92
    /// Maximum fitted linear plane slope (codes/px) for a tile to qualify as a flat patch.
    static let defaultFlatSlopeLimit = 0.35
    /// Maximum ratio between loudest and quietest quadrant variance in a flat tile (rejects strong edges/textures).
    static let maxQuadrantVarianceRatio = 4.0
    /// Maximum share of clipped pixels in a tile: clipping cuts grain off, so such a tile reads too quiet.
    static let maxClippedShare = 0.01
    /// Even texture (foliage, fabric) passes the flatness checks and only adds to the RMS, so only the quietest share of
    /// the flat tiles counts as grain, taken from each group of tiles next to each other in brightness.
    static let quietestShare = 0.25
    static let brightnessGroupSize = 16
    /// A zone with fewer flat tiles is not measured: there is nothing to tell its grain from texture by.
    static let minimumZoneTiles = 4

    static let zoneNames = ["shadows", "midtones", "highlights"]

    public struct ZoneRMS: Codable, Sendable, Equatable {
        /// Brightness zone label ("shadows", "midtones", "highlights").
        public let zone: String
        /// Number of flat tiles contributing to this zone.
        public let tileCount: Int
        /// Median luma RMS (display codes) across tiles in this zone; nil if no tiles fell in this zone.
        public let lumaRMSCodes: Double?
        /// Median print-density RMS (`-log10(Y)`) across tiles in this zone; nil if no tiles fell in this zone.
        public let densityRMS: Double?
    }

    public let tileSize: Int
    /// Tiles measured: the quietest flat ones. The grain values are nil when there are none.
    public let flatTileCount: Int
    /// Median plane-detrended luma RMS across the measured tiles, in display codes.
    public let overallLumaRMSCodes: Double?
    /// Median plane-detrended print-density RMS across the measured tiles.
    public let overallDensityRMS: Double?
    /// Standardized skewness (3rd central moment / σ³) of plane-detrended luma grain residuals in the measured tiles.
    public let amplitudeSkew: Double?
    /// Ratio of detrended chroma RMS `sqrt((σ_{R-G}² + σ_{B-G}²)/2)` to luma RMS (0 = pure monochrome grain).
    public let colorShare: Double?
    /// High-to-low radial NPS power ratio (~1 for white noise, < 1 for clumped multi-pixel grain).
    public let highToLowPower: Double?
    /// Radially averaged 2D Hann-windowed noise power spectrum (print density² per bin, `0...(tileSize/2)`).
    public let noisePowerSpectrum: [Double]
    /// RMS grain broken down by brightness zone: shadows (0–64), midtones (64–192), highlights (192–255).
    public let zones: [ZoneRMS]

    public static func measure(_ frame: MeasuredFrame, tileSize: Int = defaultTileSize) -> GrainMetrics {
        let tile = max(16, 1 << Int(log2(Double(max(16, tileSize)))))
        let w = frame.width
        let h = frame.height
        guard w >= tile, h >= tile else {
            return .none(tileSize: tile)
        }

        // Precompute centered coordinates (x, y) and Σ x² = Σ y² for closed-form linear plane detrending.
        let n = tile * tile
        let center = 0.5 * Double(tile - 1)
        var cx = [Double](repeating: 0, count: n)
        var cy = [Double](repeating: 0, count: n)
        var sumSqCoord = 0.0
        for row in 0..<tile {
            let y = Double(row) - center
            for col in 0..<tile {
                let x = Double(col) - center
                cx[row * tile + col] = x
                cy[row * tile + col] = y
                sumSqCoord += x * x
            }
        }

        func detrendPlane(_ values: [Double]) -> (residuals: [Double], slope: Double, mean: Double) {
            let mean = vDSP.mean(values)
            var sumX = 0.0
            var sumY = 0.0
            for i in 0..<n {
                let d = values[i] - mean
                sumX += d * cx[i]
                sumY += d * cy[i]
            }
            let bx = sumX / sumSqCoord
            let by = sumY / sumSqCoord
            var residuals = [Double](repeating: 0, count: n)
            for i in 0..<n {
                residuals[i] = (values[i] - mean) - bx * cx[i] - by * cy[i]
            }
            return (residuals, hypot(bx, by), mean)
        }

        struct TileStats {
            let meanLuma: Double
            let slope: Double
            let varianceRatio: Double
            let isClipped: Bool
            let lumaRMS: Double
            let densityRMS: Double
            let skew: Double
            let colorShare: Double
            let detrendedDensities: [Double]

            func scaled(by gain: Double) -> TileStats {
                TileStats(
                    meanLuma: meanLuma, slope: slope, varianceRatio: varianceRatio, isClipped: isClipped, lumaRMS: gain * lumaRMS,
                    densityRMS: gain * densityRMS, skew: skew, colorShare: colorShare, detrendedDensities: detrendedDensities)
            }
        }

        let half = tile / 2
        var candidates: [TileStats] = []
        for top in stride(from: 0, through: h - tile, by: tile) {
            for left in stride(from: 0, through: w - tile, by: tile) {
                var lumas = [Double](repeating: 0, count: n)
                var densities = [Double](repeating: 0, count: n)
                var rg = [Double](repeating: 0, count: n)
                var bg = [Double](repeating: 0, count: n)
                var clippedShare = 0.0
                var idx = 0
                for row in 0..<tile {
                    let rowStart = (top + row) * w + left
                    for col in 0..<tile {
                        let c = frame.codes[rowStart + col]
                        let luma = MeasuredFrame.luma(c)
                        clippedShare += Double(frame.clippedShare[rowStart + col]) / Double(n)
                        lumas[idx] = luma
                        densities[idx] = -log10(max(MeasuredFrame.linearLuminance(c), darkestLuminance))
                        rg[idx] = c.x - c.y
                        bg[idx] = c.z - c.y
                        idx += 1
                    }
                }

                let (lumaRes, slope, meanLuma) = detrendPlane(lumas)
                let (densityRes, _, _) = detrendPlane(densities)
                let (rgRes, _, _) = detrendPlane(rg)
                let (bgRes, _, _) = detrendPlane(bg)

                // Check quadrant residual variance uniformity so symmetric edges/textures aren't mistaken for flat grain.
                var qVar = [0.0, 0.0, 0.0, 0.0]
                let qCount = Double(half * half)
                for row in 0..<tile {
                    for col in 0..<tile {
                        let r = lumaRes[row * tile + col]
                        let q = (row < half ? 0 : 2) + (col < half ? 0 : 1)
                        qVar[q] += r * r
                    }
                }
                for q in 0..<4 { qVar[q] /= qCount }
                let maxQ = qVar.max() ?? 0
                let minQ = qVar.min() ?? 0
                let varianceRatio = maxQ > 1e-6 ? maxQ / max(minQ, 1e-6) : 1.0

                let lumaRMS = vDSP.meanSquare(lumaRes).squareRoot()
                let densityRMS = vDSP.meanSquare(densityRes).squareRoot()
                let m3 = lumaRes.reduce(0.0) { $0 + $1 * $1 * $1 } / Double(n)
                let skew = lumaRMS > 1e-9 ? m3 / (lumaRMS * lumaRMS * lumaRMS) : 0.0
                let rgRMS = vDSP.meanSquare(rgRes).squareRoot()
                let bgRMS = vDSP.meanSquare(bgRes).squareRoot()
                let chromaRMS = sqrt(0.5 * (rgRMS * rgRMS + bgRMS * bgRMS))
                let colorShare = lumaRMS > 1e-9 ? chromaRMS / lumaRMS : 0.0

                candidates.append(
                    TileStats(
                        meanLuma: meanLuma, slope: slope, varianceRatio: varianceRatio, isClipped: clippedShare > maxClippedShare,
                        lumaRMS: lumaRMS, densityRMS: densityRMS, skew: skew, colorShare: colorShare,
                        detrendedDensities: densityRes))
            }
        }

        let flat = candidates.filter {
            !$0.isClipped && $0.slope <= defaultFlatSlopeLimit && $0.varianceRatio <= maxQuadrantVarianceRatio
        }
        let zoneRanges = [0.0..<64.0, 64.0..<192.0, 192.0..<256.0]
        var selected: [TileStats] = []
        /// How far down the spread of its group's tiles each selected one sits, in standard deviations.
        var depths: [Double] = []
        for range in zoneRanges {
            let inZone = flat.filter { range.contains($0.meanLuma) }.sorted { $0.meanLuma < $1.meanLuma }
            guard inZone.count >= minimumZoneTiles else { continue }
            let groupCount = max(1, inZone.count / brightnessGroupSize)
            for group in 0..<groupCount {
                let tiles = inZone[(group * inZone.count / groupCount)..<((group + 1) * inZone.count / groupCount)]
                let kept = Int((Double(tiles.count) * quietestShare).rounded(.up))
                selected += tiles.sorted { $0.lumaRMS < $1.lumaRMS }.prefix(kept)
                depths += Array(repeating: selectionDepth(kept: kept, of: tiles.count), count: kept)
            }
        }
        guard !selected.isEmpty else { return .none(tileSize: tile) }

        let spectrum = radialNoisePowerSpectrum(tiles: selected.map(\.detrendedDensities), tile: tile)
        let nps = Array(spectrum.power.prefix(tile / 2 + 1))
        let highToLow = highToLowPowerRatio(nps)
        let bias = readingBias(spectrum, tile: tile)
        selected = zip(selected, depths).map { stats, depth in
            stats.scaled(by: 1 / (bias.detrended * max(0.5, 1 - depth * bias.spread)))
        }

        let zones = zip(zoneNames, zoneRanges).map { name, range -> ZoneRMS in
            let inZone = selected.filter { range.contains($0.meanLuma) }
            guard !inZone.isEmpty else { return ZoneRMS(zone: name, tileCount: 0, lumaRMSCodes: nil, densityRMS: nil) }
            return ZoneRMS(
                zone: name,
                tileCount: inZone.count,
                lumaRMSCodes: median(inZone.map(\.lumaRMS)),
                densityRMS: median(inZone.map(\.densityRMS)))
        }

        return GrainMetrics(
            tileSize: tile,
            flatTileCount: selected.count,
            overallLumaRMSCodes: median(selected.map(\.lumaRMS)),
            overallDensityRMS: median(selected.map(\.densityRMS)),
            amplitudeSkew: median(selected.map(\.skew)),
            colorShare: median(selected.map(\.colorShare)),
            highToLowPower: highToLow,
            noisePowerSpectrum: nps,
            zones: zones
        )
    }

    private static func none(tileSize: Int) -> GrainMetrics {
        GrainMetrics(
            tileSize: tileSize, flatTileCount: 0, overallLumaRMSCodes: nil, overallDensityRMS: nil, amplitudeSkew: nil,
            colorShare: nil, highToLowPower: nil, noisePowerSpectrum: [],
            zones: zoneNames.map { ZoneRMS(zone: $0, tileCount: 0, lumaRMSCodes: nil, densityRMS: nil) })
    }

    /// Expected distance below the mean, in standard deviations, of the median of the quietest `kept` of `count` normal
    /// readings (Blom's plotting position; the normal quantile is Abramowitz & Stegun 26.2.23).
    static func selectionDepth(kept: Int, of count: Int) -> Double {
        let share = (0.5 * Double(kept + 1) - 0.375) / (Double(count) + 0.25)
        guard share < 0.5 else { return 0 }
        let t = (-2 * log(share)).squareRoot()
        return t - (2.515517 + t * (0.802853 + t * 0.010328)) / (1 + t * (1.432788 + t * (0.189269 + t * 0.001308)))
    }

    /// Why a tile reads grain low, from the grain's spectrum; both grow with the clumps, since a tile then holds fewer.
    /// - `detrended`: the share of the RMS left after the plane fit takes 3 of the tile's modes, all at low frequency.
    /// - `spread`: the relative deviation of a tile's RMS. The variance of a mean square is 2 Σ P² / (Σ P)², half that for
    ///   its square root.
    private static func readingBias(_ spectrum: (power: [Double], modes: [Int]), tile: Int) -> (detrended: Double, spread: Double) {
        let total = zip(spectrum.power, spectrum.modes).reduce(0) { $0 + $1.0 * Double($1.1) }
        guard total > 0, spectrum.power.count > 2 else { return (1, 0) }
        let squares = zip(spectrum.power, spectrum.modes).reduce(0) { $0 + $1.0 * $1.0 * Double($1.1) }
        let lowest = 0.5 * (spectrum.power[1] + spectrum.power[2])
        return ((1 / (1 + 3 * lowest / total)).squareRoot(), (0.5 * squares).squareRoot() / total)
    }

    /// 2D Hann-windowed radial noise power spectrum with Parseval normalization (`1 / Σ w²`), out to the corners of the
    /// frequency plane, and the number of modes in each bin.
    private static func radialNoisePowerSpectrum(tiles: [[Double]], tile: Int) -> (power: [Double], modes: [Int]) {
        guard !tiles.isEmpty else { return ([], []) }
        let log2n = vDSP_Length(tile.trailingZeroBitCount)
        guard let setup = vDSP_create_fftsetupD(log2n, FFTRadix(kFFTRadix2)) else { return ([], []) }
        defer { vDSP_destroy_fftsetupD(setup) }

        let n = tile * tile
        let hann1D = (0..<tile).map { i in 0.5 * (1.0 - cos(2.0 * .pi * Double(i) / Double(tile - 1))) }
        var window2D = [Double](repeating: 0, count: n)
        var windowEnergy = 0.0
        for row in 0..<tile {
            for col in 0..<tile {
                let w = hann1D[row] * hann1D[col]
                window2D[row * tile + col] = w
                windowEnergy += w * w
            }
        }
        let normScale = windowEnergy > 0 ? 1.0 / windowEnergy : 1.0 / Double(n)

        var power = [Double](repeating: 0, count: n)
        var real = [Double](repeating: 0, count: n)
        var imaginary = [Double](repeating: 0, count: n)
        for plane in tiles {
            vDSP.multiply(plane, window2D, result: &real)
            vDSP.fill(&imaginary, with: 0)
            real.withUnsafeMutableBufferPointer { re in
                imaginary.withUnsafeMutableBufferPointer { im in
                    guard let realp = re.baseAddress, let imagp = im.baseAddress else { return }
                    var split = DSPDoubleSplitComplex(realp: realp, imagp: imagp)
                    vDSP_fft2d_zipD(setup, &split, 1, 0, log2n, log2n, FFTDirection(kFFTDirection_Forward))
                }
            }
            vDSP.add(power, vDSP.multiply(normScale, vDSP.add(vDSP.square(real), vDSP.square(imaginary))), result: &power)
        }

        let binCount = Int(hypot(Double(tile / 2), Double(tile / 2)).rounded()) + 1
        var sums = [Double](repeating: 0, count: binCount)
        var counts = [Int](repeating: 0, count: binCount)
        let tileCount = Double(tiles.count)
        for v in 0..<tile {
            for u in 0..<tile {
                let (fu, fv) = (min(u, tile - u), min(v, tile - v))
                let bin = Int(hypot(Double(fu), Double(fv)).rounded())
                sums[bin] += power[v * tile + u] / tileCount
                counts[bin] += 1
            }
        }
        return (zip(sums, counts).map { $1 > 0 ? $0 / Double($1) : 0 }, counts)
    }

    private static func highToLowPowerRatio(_ nps: [Double]) -> Double {
        guard nps.count >= 5 else { return 0 }
        let n = nps.count - 1
        let low = nps[1...(n / 4)]
        let high = nps[(3 * n / 4)...n]
        let lowMean = low.reduce(0, +) / Double(low.count)
        let highMean = high.reduce(0, +) / Double(high.count)
        return lowMean > .leastNonzeroMagnitude ? highMean / lowMean : 0
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? 0.5 * (sorted[mid - 1] + sorted[mid]) : sorted[mid]
    }
}

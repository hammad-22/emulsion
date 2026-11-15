import Accelerate
import CoreImage
import EmulsionFixtures
import Foundation
import simd

@testable import EmulsionCore

/// Statistics for the grain tests and proof (MOV-30): moments, correlations, area reduction and
/// radially averaged periodograms. Arrays are fields stored row by row, `width` values per row.
enum GrainMeasurement {
    static func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }

    static func standardDeviation(_ v: [Double]) -> Double {
        let m = mean(v)
        return (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count)).squareRoot()
    }

    /// Fourth standardized moment minus 3 (0 for a Gaussian, −1.2 for a uniform).
    static func excessKurtosis(_ v: [Double]) -> Double {
        let m = mean(v)
        let (m2, m4) = v.reduce((0.0, 0.0)) { sums, x in
            let d2 = (x - m) * (x - m)
            return (sums.0 + d2, sums.1 + d2 * d2)
        }
        let n = Double(v.count)
        return (m4 / n) / ((m2 / n) * (m2 / n)) - 3
    }

    static func correlation(_ x: [Double], _ y: [Double]) -> Double {
        let (mx, my) = (mean(x), mean(y))
        var (sxy, sxx, syy) = (0.0, 0.0, 0.0)
        for (a, b) in zip(x, y) {
            sxy += (a - mx) * (b - my)
            sxx += (a - mx) * (a - mx)
            syy += (b - my) * (b - my)
        }
        return sxy / (sxx * syy).squareRoot()
    }

    /// Correlation between each value and its neighbour `dx` columns and `dy` rows away.
    static func lagCorrelation(_ v: [Double], width: Int, height: Int, dx: Int, dy: Int) -> Double {
        var (a, b) = ([Double](), [Double]())
        a.reserveCapacity(v.count)
        b.reserveCapacity(v.count)
        for y in 0..<(height - dy) {
            for x in 0..<(width - dx) {
                a.append(v[y * width + x])
                b.append(v[(y + dy) * width + x + dx])
            }
        }
        return correlation(a, b)
    }

    /// P3 encoding (the sRGB transfer function) of display-linear values, ×255.
    static func codes(_ linear: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(Fixtures.encode(linear.x), Fixtures.encode(linear.y), Fixtures.encode(linear.z)) * 255
    }

    /// Area (box) reduction by `scale` source pixels per output pixel, `outWidth`×`outHeight` output
    /// pixels, the first starting `origin` source pixels into the source (both axes): each output pixel is the mean of the source over its square,
    /// partial source pixels weighted by their overlap. Also returns the mean over output pixels of
    /// Σw² (the variance a white field keeps; 1/scale² only when `scale` is whole).
    static func areaReduced(
        _ source: [SIMD3<Double>], width: Int, origin: Double = 0, scale: Double, outWidth: Int, outHeight: Int
    ) -> (values: [SIMD3<Double>], meanSquaredWeight: Double) {
        func weights(_ i: Int) -> [(index: Int, weight: Double)] {
            let (lo, hi) = (origin + Double(i) * scale, origin + Double(i + 1) * scale)
            return (Int(lo.rounded(.down))..<Int(hi.rounded(.up))).map { j in
                (j, (min(Double(j + 1), hi) - max(Double(j), lo)) / scale)
            }
        }
        let columns = (0..<outWidth).map(weights)
        let rows = (0..<outHeight).map(weights)
        var values = [SIMD3<Double>](repeating: .zero, count: outWidth * outHeight)
        var squared = 0.0
        for (oy, row) in rows.enumerated() {
            for (ox, column) in columns.enumerated() {
                var sum = SIMD3<Double>.zero
                for (y, wy) in row {
                    for (x, wx) in column { sum += source[y * width + x] * (wx * wy) }
                }
                values[oy * outWidth + ox] = sum
                squared += row.reduce(0) { $0 + $1.weight * $1.weight } * column.reduce(0) { $0 + $1.weight * $1.weight }
            }
        }
        return (values, squared / Double(outWidth * outHeight))
    }

    /// Radially averaged periodogram |DFT|²/N² of `block`×`block` tiles (each tile's mean removed),
    /// averaged over the tiles that fit, in `bands` equal bands of radial frequency from 0 to 0.5
    /// cycles per pixel (DC excluded). A white field of variance σ² gives σ² in every band.
    static func radialPowerSpectrum(_ v: [Double], width: Int, height: Int, block: Int = 64, bands: Int = 10)
        -> [(frequency: Double, power: Double)]
    {
        guard
            let dft = try? vDSP.DiscreteFourierTransform(
                previousDFT: nil, count: block, direction: .forward, transformType: .complexComplex, ofType: Double.self)
        else { return [] }
        var sums = [Double](repeating: 0, count: bands)
        var counts = [Double](repeating: 0, count: bands)
        let n = Double(block * block)
        for by in 0..<(height / block) {
            for bx in 0..<(width / block) {
                var tile = [Double](repeating: 0, count: block * block)
                for y in 0..<block {
                    for x in 0..<block { tile[y * block + x] = v[(by * block + y) * width + bx * block + x] }
                }
                let m = mean(tile)
                var re = tile.map { $0 - m }
                var im = [Double](repeating: 0, count: block * block)
                for pass in 0..<2 {
                    for line in 0..<block {
                        let indices = (0..<block).map { pass == 0 ? line * block + $0 : $0 * block + line }
                        let (outRe, outIm) = dft.transform(real: indices.map { re[$0] }, imaginary: indices.map { im[$0] })
                        for (k, i) in indices.enumerated() { (re[i], im[i]) = (outRe[k], outIm[k]) }
                    }
                }
                for fy in 0..<block {
                    for fx in 0..<block where fx != 0 || fy != 0 {
                        let u = Double(fx <= block / 2 ? fx : fx - block) / Double(block)
                        let w = Double(fy <= block / 2 ? fy : fy - block) / Double(block)
                        let band = Int((u * u + w * w).squareRoot() / 0.5 * Double(bands))
                        guard band < bands else { continue }
                        let i = fy * block + fx
                        sums[band] += (re[i] * re[i] + im[i] * im[i]) / n
                        counts[band] += 1
                    }
                }
            }
        }
        return (0..<bands).map { band -> (frequency: Double, power: Double) in
            let frequency: Double = (Double(band) + 0.5) * 0.5 / Double(bands)
            let power: Double = sums[band] / max(counts[band], 1)
            return (frequency, power)
        }
    }

    // MARK: Renders

    /// A uniform neutral scene `stops` from mid-gray.
    static func flat(stops: Double, width: Int, height: Int) -> CIImage {
        SceneFixtures.flat(0.18 * pow(2, stops), width: width, height: height)
    }

    /// Display-linear P3 values of the `size`×`size` square at (`x`, `y`) in `image`.
    static func linearCrop(_ image: CIImage, x: Int = 0, y: Int = 0, size: Int) -> [SIMD3<Double>] {
        Fixtures.encodedFloats(image.cropped(to: CGRect(x: x, y: y, width: size, height: size)), space: SceneFixtures.linearP3)
    }

    /// Standard deviation of display luma in codes.
    static func lumaSD(_ linear: [SIMD3<Double>]) -> Double { standardDeviation(linear.map { EmulsionTestCase.luma(codes($0)) }) }

    /// Standard deviation per channel, in codes.
    static func channelSD(_ linear: [SIMD3<Double>]) -> SIMD3<Double> {
        let c = linear.map(codes)
        return SIMD3((0..<3).map { i in standardDeviation(c.map { $0[i] }) })
    }
}

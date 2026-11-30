import Foundation
import simd

/// A deterministic stand-in for a camera sensor: exposure, shot and read noise, clipping and hand motion.
/// Pixels are row-major, top row first, as in `HighlightTruthScenes`.
public struct SimulatedSensor: Sendable {
    public let width: Int
    public let height: Int

    /// Placeholder, not a device measurement: full well in electrons at the clip, so SNR at the clip is 100.
    public static let fullWellElectrons = 10_000.0

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// Captures `truth` scaled by 2^`exposureStops`, with shot noise (Poisson, as a Gaussian) and Gaussian
    /// read noise of `readNoise` (linear), clipped at `clipLevel` per channel. `shift` moves the content by
    /// whole pixels (right and down are positive), replicating the edges. `addsNoise: false` gives the noiseless capture.
    public func capture(
        truth: [SIMD3<Float>], exposureStops: Double, clipLevel: Double, readNoise: Double, seed: UInt64,
        shift: (dx: Int, dy: Int) = (0, 0), addsNoise: Bool = true
    ) -> [SIMD3<Float>] {
        precondition(truth.count == width * height)
        var random = SplitMix64(seed: seed)
        let exposure = exp2(exposureStops)
        let electronsPerUnit = Self.fullWellElectrons / clipLevel
        var out = [SIMD3<Float>](repeating: .zero, count: truth.count)
        for y in 0..<height {
            for x in 0..<width {
                let sourceX = min(width - 1, max(0, x - shift.dx))
                let sourceY = min(height - 1, max(0, y - shift.dy))
                let signal = SIMD3<Double>(truth[sourceY * width + sourceX]) * exposure
                var pixel = signal
                for c in 0..<3 where addsNoise {
                    let shotSigma = (max(0, signal[c]) * electronsPerUnit).squareRoot() / electronsPerUnit
                    pixel[c] += shotSigma * random.nextGaussian() + readNoise * random.nextGaussian()
                }
                out[y * width + x] = SIMD3<Float>(simd_min(pixel, SIMD3(repeating: clipLevel)))
            }
        }
        return out
    }
}

/// SplitMix64 (Steele, Lea and Flood 2014) with Box–Muller normals; deterministic across platforms.
private struct SplitMix64 {
    private var state: UInt64
    private var spareGaussian: Double?

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in (0, 1]: 53 random bits.
    mutating func nextUnit() -> Double { (Double(next() >> 11) + 1) / Double(UInt64(1) << 53) }

    mutating func nextGaussian() -> Double {
        if let spare = spareGaussian {
            spareGaussian = nil
            return spare
        }
        let radius = (-2 * log(nextUnit())).squareRoot()
        let angle = 2 * Double.pi * nextUnit()
        spareGaussian = radius * sin(angle)
        return radius * cos(angle)
    }
}

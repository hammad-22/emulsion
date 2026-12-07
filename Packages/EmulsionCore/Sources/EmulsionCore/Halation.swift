import CoreImage
import Foundation
import Synchronization
import simd

/// Halation: light that crosses the emulsion, reflects at the back of the base and re-exposes the
/// emulsion from behind (`docs/FILM-THEORY.md` §6.1). Linear in exposure: no threshold, no limiter.
/// The film kernels add the glow to each layer's exposure (`exposeLayers`); the kernels
/// `halationSource`, `halationConvolution` and `exposureWithHalation` mirror this; names match.
enum Halation {
    /// Refractive index of the base: cellulose triacetate, textbook value (not on any film datasheet).
    static let baseIndex = 1.48
    /// Base thickness and the forward-peaking exponent m of the light entering the base (it is not Lambertian; the
    /// profile is R(θ)·cos^(4+m)θ): calibrated together to the owner's film (51 lamps; docs/FILM-THEORY.md §6.1). The
    /// pair is degenerate (0.140 mm with m = 4.6 fits as well). `Tools/halation-kernel` tabulates the same profile.
    static let baseThicknessMillimetres = 0.127
    static let forwardExponent = 3.3
    /// The kernel stops here, dropping about 6% of the profile's energy (renormalized); engineering choice.
    static let supportRadiusMillimetres = 0.5
    /// Film-plane pitch of the grid the glow is convolved on: the source is area-averaged to it and the glow returned
    /// bilinearly (docs/ENGINE.md, "Halation").
    static let workingPitchMillimetres = 0.04
    /// Returned light per unit of exposing light at halation 1 (unbacked); calibrated with the lamp energy so lamps
    /// and tubes match the owner's film (docs/FILM-THEORY.md §6.1). Small, so lit surfaces get no visible fringe.
    static let maxReturn = 0.005
    /// Green layer's share of red's halation unless the stock sets one: the film's rims are red-orange (hue 35–48°); at
    /// 0.5 ours read amber (docs/FILM-THEORY.md §6.1).
    static let defaultGreenShare = 0.03

    /// Unpolarized Fresnel reflectance at the back of the base (base → air) for a ray at sin θ; 1 beyond the critical
    /// angle (total internal reflection).
    static func backReflectance(sinTheta s: Double) -> Double {
        let n = baseIndex
        let transmitted = n * s
        guard transmitted < 1 else { return 1 }
        let cosIncident = (1 - s * s).squareRoot()
        let cosTransmitted = (1 - transmitted * transmitted).squareRoot()
        let rs = (n * cosIncident - cosTransmitted) / (n * cosIncident + cosTransmitted)
        let rp = (cosIncident - n * cosTransmitted) / (cosIncident + n * cosTransmitted)
        return (rs * rs + rp * rp) / 2
    }

    /// The single-bounce profile R(θ)·cos^(4+m)θ with tan θ = r / 2t, at `radius` mm from the source; unnormalized
    /// (the kernel weights are).
    static func profile(radiusMillimetres radius: Double) -> Double {
        profile(radiusMillimetres: radius, baseThicknessMillimetres: baseThicknessMillimetres, forwardExponent: forwardExponent)
    }

    /// `profile(radiusMillimetres:)` for base thickness `t` and forward exponent `m` (the lab's tuning passes its own).
    static func profile(radiusMillimetres radius: Double, baseThicknessMillimetres t: Double, forwardExponent m: Double) -> Double {
        let u = radius / (2 * t)
        let cosTheta = 1 / (1 + u * u).squareRoot()
        return backReflectance(sinTheta: u * cosTheta) * pow(cosTheta, 4 + m)
    }

    /// Where the profile peaks: the critical angle's radius 2t·tan θc = 2t/√(n² − 1).
    static let peakRadiusMillimetres = 2 * baseThicknessMillimetres / (baseIndex * baseIndex - 1).squareRoot()

    /// Film-plane millimetres per image pixel: the image's long edge spans the frame.
    static func millimetresPerPixel(longEdge: Double) -> Double { FilmLook.frameWidthMillimetres / longEdge }

    /// The convolution's taps on a grid of `pitch` mm: (2·radius + 1)² weights, row by row from the bottom-left, each
    /// the profile integrated over its cell (8 × 8 samples) inside the support, normalized to sum 1; and the same as the
    /// image `halationConvolution` samples (r = g = b = weight, nearest sampling).
    struct KernelWeights: Sendable {
        let radius: Int
        let values: [Float]
        let taps: CIImage

        init(radius: Int, values: [Float]) {
            self.radius = radius
            self.values = values
            let side = 2 * radius + 1
            let pixels = values.flatMap { (w: Float) -> [Float] in [w, w, w, 1] }
            taps = CIImage(
                bitmapData: pixels.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: side * 4 * MemoryLayout<Float>.size,
                size: CGSize(width: side, height: side), format: .RGBAf, colorSpace: nil
            ).samplingNearest()
        }
    }

    /// Sub-samples per cell side when integrating the profile over a tap's cell.
    static let cellSamples = 8
    /// Pitches kept: the 40 µm grid and a few image pitches coarser than it (thumbnails). Keyed by the exact pitch, so a
    /// render's weights never depend on which pitch was cached first.
    private static let weightCache = KernelWeightCache<Double>(capacity: 8)

    static func kernelWeights(pitchMillimetres pitch: Double) -> KernelWeights {
        weightCache.weights(for: pitch) {
            integratedWeights(
                pitchMillimetres: pitch, radius: Int((supportRadiusMillimetres / pitch + 0.5).rounded(.up)),
                supportRadiusMillimetres: supportRadiusMillimetres, profile: profile(radiusMillimetres:))
        }
    }

    /// The taps of `profile` (of the radius in mm) on a grid of `pitch` mm out to `radius` taps: each its integral over
    /// the tap's cell (`cellSamples`² samples) inside `support` mm, normalized to sum 1.
    static func integratedWeights(
        pitchMillimetres pitch: Double, radius: Int, supportRadiusMillimetres support: Double, profile: (Double) -> Double
    ) -> KernelWeights {
        let side = 2 * radius + 1
        var values = [Double](repeating: 0, count: side * side)
        for j in -radius...radius {
            for i in -radius...radius {
                var sum = 0.0
                for sy in 0..<cellSamples {
                    for sx in 0..<cellSamples {
                        let x = (Double(i) + (Double(sx) + 0.5) / Double(cellSamples) - 0.5) * pitch
                        let y = (Double(j) + (Double(sy) + 0.5) / Double(cellSamples) - 0.5) * pitch
                        let r = (x * x + y * y).squareRoot()
                        if r <= support { sum += profile(r) }
                    }
                }
                values[(j + radius) * side + i + radius] = sum
            }
        }
        let total = values.reduce(0, +)
        return KernelWeights(radius: radius, values: values.map { Float($0 / total) })
    }

    /// Kernel weights by key, most recently used last, at most `capacity`.
    final class KernelWeightCache<Key: Equatable & Sendable>: Sendable {
        private let capacity: Int
        private let entries = Mutex<[(key: Key, weights: KernelWeights)]>([])

        init(capacity: Int) { self.capacity = capacity }

        var count: Int { entries.withLock { $0.count } }

        /// The cached weights for `key`, else `make()`'s, kept. `make` runs outside the lock.
        func weights(for key: Key, make: () -> KernelWeights) -> KernelWeights {
            let cached = entries.withLock { cache -> KernelWeights? in
                guard let index = cache.firstIndex(where: { $0.key == key }) else { return nil }
                cache.append(cache.remove(at: index))
                return cache.last?.weights
            }
            if let cached { return cached }
            let weights = make()
            entries.withLock { cache in
                cache.append((key, weights))
                if cache.count > capacity { cache.removeFirst(cache.count - capacity) }
            }
            return weights
        }
    }

    /// k per layer (red, green, blue): returned light per unit of exposing light. `amount` (0…1) maps to 0…`maxReturn`
    /// (`Halation.maxReturn`, or `measuredMaxReturn` for a render with a measured map); blue is 0, the yellow filter
    /// layer stops blue above the green and red layers.
    static func layerReturn(
        amount: Double, backing: AntihalationBacking, greenShare: Double, maxReturn: Double = Halation.maxReturn
    ) -> SIMD3<Double> {
        let red = amount * maxReturn * backing.returnFraction
        return SIMD3(red, red * greenShare, 0)
    }

    /// Layer exposure with its halation: E′ = (E + k·glow) / (1 + k). Film speed is defined on
    /// uniform patches, which already include their own halation, so a uniform field is unchanged.
    static func exposureWithHalation(_ exposure: SIMD3<Double>, glow: SIMD3<Double>, layerReturn k: SIMD3<Double>) -> SIMD3<Double> {
        (exposure + k * glow) / (1 + k)
    }

    /// The film kernels' `k` and the rows of `model`'s inverse sensitivity, which carry the change of
    /// layer exposure back to the light highlight chroma retention sees. `maxReturn`: `Halation.maxReturn`, or
    /// `measuredMaxReturn` with a measured map (MOV-158). `tuning`: the lab build's (`Halation+Tuning`).
    static func kernelArguments(
        for model: FilmModel, amount: Double, backing: AntihalationBacking, maxReturn: Double = Halation.maxReturn,
        tuning: HalationTuning = .approved
    ) -> [CIVector] {
        guard tuning == .approved else {
            return tunedKernelArguments(for: model, amount: amount, backing: backing, maxReturn: maxReturn, tuning: tuning)
        }
        return [CIVector(layerReturn(amount: amount, backing: backing, greenShare: model.halationGreenShare, maxReturn: maxReturn), w: 0)]
            + model.inverseSensitivityRows
    }

    /// The pixels of `extent` (rounded out to whole pixels) that the reflection at its edges (kernel
    /// `mirroredEdges`) reads to fill `rect`: the rect itself inside, its reflection at the edges
    /// within one image width or height, all of `extent` beyond. Asking for all of it for every tile kept a whole full-resolution
    /// intermediate.
    static func mirroredSource(of rect: CGRect, in extent: CGRect) -> CGRect {
        func reflected(_ lo: CGFloat, _ hi: CGFloat, _ start: CGFloat, _ end: CGFloat) -> (CGFloat, CGFloat) {
            guard lo >= start - (end - start), hi <= end + (end - start) else { return (start, end) }
            var (from, to) = (max(lo, start), min(hi, end))
            if lo < start { (from, to) = (min(from, start), max(to, 2 * start - lo)) }
            if hi > end { (from, to) = (min(from, 2 * end - hi), max(to, end)) }
            return (max(from, start), min(to, end))
        }
        guard !rect.isInfinite, !rect.isNull else { return extent }
        // One pixel more on each side for the nearest sampling at pixel edges.
        let wide = rect.insetBy(dx: -1, dy: -1)
        let x = reflected(wide.minX, wide.maxX, extent.minX, extent.maxX)
        let y = reflected(wide.minY, wide.maxY, extent.minY, extent.maxY)
        return CGRect(x: x.0, y: y.0, width: max(x.1 - x.0, 0), height: max(y.1 - y.0, 0)).integral
    }

    /// Halvings before a Gaussian of `sigma` image pixels, keeping it at least `minPixels` reduced pixels wide.
    static func halvings(sigma: Double, minPixels: Double, maxHalvings: Int) -> Int {
        (0...maxHalvings).last { $0 == 0 || sigma / pow(2, Double($0)) >= minPixels } ?? 0
    }

    /// The Gaussian, in reduced pixels after `halvings`, whose result has sigma `sigma` in image
    /// pixels: narrowed by the variance the halvings (a box of N px: (N² − 1)/12) and the bilinear
    /// return (N²/6) add.
    static func reducedSigma(_ sigma: Double, halvings: Int) -> Double {
        let n = pow(2, Double(halvings))
        let added = halvings == 0 ? 0 : (n * n - 1) / 12 + n * n / 6
        return max(sigma * sigma - added, 0).squareRoot() / n
    }
}

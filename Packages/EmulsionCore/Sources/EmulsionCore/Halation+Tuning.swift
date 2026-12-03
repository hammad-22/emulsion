import CoreImage
import Foundation
import Synchronization

/// The lab build's halation tuning (MOV-179, `HalationTuning`): every function here is the tuned variant of an approved
/// one, reached only when the tuning is not approved, so approved renders take the approved code, constants and weight
/// cache unchanged. Not mirrored on the CPU: lab only, deletable with the lab's other files.
extension Halation {
    /// The tuned kernel's radius stops at this many taps, about 1.5× the approved kernel's 13 (0.5 mm on the 40 µm grid):
    /// the convolution's cost goes as the taps, 41² against 27², so at most about 2.3× the approved cost. A larger
    /// support coarsens the tuned working grid instead (`tunedWorkingPitch`).
    static let maximumTunedKernelRadius = 20
    /// The least gap between a tuned evidence range's lower and upper edge: the kernels' smoothstep(a, b, x) divides by
    /// b − a, so equal edges (which `HalationTuning.clamped()` allows) become this narrow a step instead.
    static let minimumEdgeSeparation = 1e-3
    /// Tuned kernels kept, most recently used last: a slider drag makes a new one per step, so the cache stays small.
    static let cachedTunedKernels = 4
    private static let tunedWeightCache = Mutex<[(key: TunedKernelKey, weights: KernelWeights)]>([])

    private struct TunedKernelKey: Equatable {
        let pitch, thickness, exponent, support: Double
    }

    /// The film kernels' arguments under `tuning`: the layer return times 2^`returnGainStops`, with the tuned green
    /// share if set, else the stock's.
    static func tunedKernelArguments(
        for model: FilmModel, amount: Double, backing: AntihalationBacking, tuning: HalationTuning
    ) -> [CIVector] {
        let greenShare = tuning.greenShare ?? model.halationGreenShare
        // The gain multiplies the return `layerReturn` uses (`maxReturn` today; whatever MOV-158 passes once it adds a
        // `maxReturn:` argument).
        let k = layerReturn(amount: amount, backing: backing, greenShare: greenShare) * pow(2, tuning.returnGainStops)
        return [CIVector(k, w: 0)] + model.inverseSensitivityRows
    }

    /// The working grid's pitch for `tuning`: `pitch`, coarsened when the tuned support would need more than
    /// `maximumTunedKernelRadius` taps on it.
    static func tunedWorkingPitch(_ pitch: Double, tuning: HalationTuning) -> Double {
        max(pitch, tuning.supportRadiusMillimetres / (Double(maximumTunedKernelRadius) - 0.5))
    }

    /// The tuned single-bounce profile R(θ)·cos^(4+m)θ, `profile(radiusMillimetres:)` with the base thickness and
    /// forward exponent of `tuning`.
    static func tunedProfile(radiusMillimetres radius: Double, tuning: HalationTuning) -> Double {
        let u = radius / (2 * tuning.baseThicknessMillimetres)
        let cosTheta = 1 / (1 + u * u).squareRoot()
        return backReflectance(sinTheta: u * cosTheta) * pow(cosTheta, 4 + tuning.forwardExponent)
    }

    /// `kernelWeights(pitchMillimetres:)` for the tuned profile and support, kept in a small cache of its own. A copy of
    /// its integration, so the approved weights and their cache stay untouched.
    static func tunedKernelWeights(pitchMillimetres pitch: Double, tuning: HalationTuning) -> KernelWeights {
        let support = tuning.supportRadiusMillimetres
        let key = TunedKernelKey(
            pitch: pitch, thickness: tuning.baseThicknessMillimetres, exponent: tuning.forwardExponent, support: support)
        let cached = tunedWeightCache.withLock { cache -> KernelWeights? in
            guard let index = cache.firstIndex(where: { $0.key == key }) else { return nil }
            cache.append(cache.remove(at: index))
            return cache.last?.weights
        }
        if let cached { return cached }
        let radius = min(Int((support / pitch + 0.5).rounded(.up)), maximumTunedKernelRadius)
        let side = 2 * radius + 1
        let samples = cellSamples
        var values = [Double](repeating: 0, count: side * side)
        for j in -radius...radius {
            for i in -radius...radius {
                var sum = 0.0
                for sy in 0..<samples {
                    for sx in 0..<samples {
                        let x = (Double(i) + (Double(sx) + 0.5) / Double(samples) - 0.5) * pitch
                        let y = (Double(j) + (Double(sy) + 0.5) / Double(samples) - 0.5) * pitch
                        let r = (x * x + y * y).squareRoot()
                        if r <= support { sum += tunedProfile(radiusMillimetres: r, tuning: tuning) }
                    }
                }
                values[(j + radius) * side + i + radius] = sum
            }
        }
        let total = values.reduce(0, +)
        let weights = KernelWeights(radius: radius, values: values.map { Float($0 / total) })
        tunedWeightCache.withLock { cache in
            cache.append((key, weights))
            if cache.count > cachedTunedKernels { cache.removeFirst(cache.count - cachedTunedKernels) }
        }
        return weights
    }

    /// Tuned kernels held; for tests.
    static var tunedKernelCacheCount: Int { tunedWeightCache.withLock { $0.count } }

    /// The source kernel's `energy` with the tuned extended-area stops: min(`extendedAreaStops`, lamp stops), as
    /// `highlightEnergy(stops:clipLevel:)` takes the approved ones. Start and full shares are not tuned here: they set the
    /// clipped light measured once per photo outside the render (`Renderer.measureClippedLight`, `ClippedHighlights`).
    static func tunedHighlightEnergy(_ energy: SIMD4<Double>, tuning: HalationTuning) -> SIMD4<Double> {
        SIMD4(energy.x, energy.y, energy.z, min(tuning.extendedAreaStops, energy.x))
    }

    /// `softClipArgument` under `tuning`: (soft-clip stops, hard-clip range, 0), the range at least
    /// `minimumEdgeSeparation` wide.
    static func tunedSoftClipArgument(_ tuning: HalationTuning) -> SIMD4<Double> {
        let hard = separated(tuning.hardClipLower, tuning.hardClipUpper)
        return SIMD4(tuning.softClipStops, hard.lower, hard.upper, 0)
    }

    /// `litArgument` under `tuning`: (0, lit-surround range, 0), the range at least `minimumEdgeSeparation` wide.
    static func tunedLitArgument(_ tuning: HalationTuning) -> SIMD4<Double> {
        let lit = separated(tuning.litSurroundLower, tuning.litSurroundUpper)
        return SIMD4(0, lit.lower, lit.upper, 0)
    }

    /// `highlightClippedLight`'s `energy` that keeps its input whole: smoothstep(−2, −1, brightest channel) is 1, since
    /// clipped light's brightest channel is never below 0.
    static let wholeClippedLight = SIMD4(0.0, -2, -1, 0)

    /// The edges with the lower one moved down to `minimumEdgeSeparation` below the upper one when they are closer:
    /// a step at the upper edge, as the equal edges mean.
    private static func separated(_ lower: Double, _ upper: Double) -> (lower: Double, upper: Double) {
        (min(lower, upper - minimumEdgeSeparation), upper)
    }
}

extension Kernels {
    /// `halationGlow` under the lab's `tuning`: the same graph with the tuned profile, support, frame width and
    /// clipped-highlight evidence. A copy of its body (lab only), so the approved glow's code is untouched.
    func tunedHalationGlow(
        of scene: CIImage, model: FilmModel, saturation: Double, estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?,
        pitch: Double, tuning: HalationTuning
    ) throws -> CIImage {
        let extent = scene.extent
        let exposure = CIVector.rows(of: model.sensitivity) + [saturation]
        let source: CIImage
        if let estimate {
            source = try run(
                halationSourceClipped, extent,
                [scene, try tunedClippedLight(estimate.highlights.light, tuning: tuning), estimate.highlights.surround]
                    + exposure
                    + [
                        CIVector(Halation.tunedHighlightEnergy(estimate.energy, tuning: tuning)),
                        CIVector(Halation.tunedLitArgument(tuning)),
                    ])
        } else {
            source = try run(halationSource, extent, [scene] + exposure)
        }
        // Film-plane millimetres per pixel over the tuned frame width; the glow only, so `millimetresPerPixel(longEdge:)`
        // keeps the engine's frame for everything else.
        let pixelPitch = tuning.frameWidthMillimetres / max(extent.width, extent.height)
        let factor = max(1, Halation.tunedWorkingPitch(pitch, tuning: tuning) / pixelPitch)
        let grid = factor > 1 ? try tentAveraged(source, factor: factor) : source
        let weights = Halation.tunedKernelWeights(pitchMillimetres: pixelPitch * factor, tuning: tuning)
        let glow = try convolved(grid, weights)
        guard factor > 1 else { return glow }
        return glow.clampedToExtent()
            .transformed(
                by: CGAffineTransform(scaleX: factor, y: factor).concatenating(
                    CGAffineTransform(translationX: extent.minX, y: extent.minY))
            ).cropped(to: extent)
    }

    /// The clipped light `light` with its soft-clip share (alpha, `highlightClippedLight`) taken again under the tuned
    /// soft-clip stops and hard-clip range; `light` itself at the approved ones. The approved kernel reads its colour
    /// whole (`Halation.wholeClippedLight`). A preview's measured light is resized, so there the share is taken from
    /// each resized pixel's mixed colour, not per full-size pixel as the approved share is: an approximation, lab only.
    func tunedClippedLight(_ light: CIImage, tuning: HalationTuning) throws -> CIImage {
        let soft = Halation.tunedSoftClipArgument(tuning)
        guard soft != Halation.softClipArgument else { return light }
        return try run(
            highlightClippedLight, light.extent,
            [light.settingAlphaOne(in: light.extent), CIVector(Halation.wholeClippedLight), CIVector(soft)])
    }
}

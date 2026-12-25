import CoreImage
import Foundation

/// The lab build's halation tuning (MOV-179, `HalationTuning`): every function here is the tuned variant of an approved
/// one, reached only when the tuning is not approved. They share the approved helpers with the tuned values passed in,
/// so approved renders compute as before (the identity tests) and keep their own weight cache. Not mirrored on the CPU:
/// lab only, deletable with the lab's other files.
extension Halation {
    /// The tuned kernel's radius stops at this many taps, about 1.5× the approved kernel's 13 (0.5 mm on the 40 µm grid):
    /// the convolution's cost goes as the taps, 41² against 27², so at most about 2.3× the approved cost. A larger
    /// support coarsens the tuned working grid instead (`tunedWorkingPitch`).
    static let maximumTunedKernelRadius = 20
    /// The least gap between a tuned evidence range's lower and upper edge: the kernels' smoothstep(a, b, x) divides by
    /// b − a, so equal edges (which `HalationTuning.clamped()` allows) become this narrow a step instead.
    static let minimumEdgeSeparation = 1e-3
    /// Tuned kernels kept: a slider drag makes a new one per step, so the cache stays small.
    static let cachedTunedKernels = 4
    private static let tunedWeightCache = KernelWeightCache<TunedKernelKey>(capacity: cachedTunedKernels)

    private struct TunedKernelKey: Equatable, Sendable {
        let pitch, thickness, exponent, support: Double
    }

    /// The film kernels' arguments under `tuning`: the layer return (with `maxReturn`, as the approved arguments take it)
    /// times 2^`returnGainStops`, with the tuned green share if set, else the stock's.
    static func tunedKernelArguments(
        for model: FilmModel, amount: Double, backing: AntihalationBacking, maxReturn: Double, tuning: HalationTuning
    ) -> [CIVector] {
        let greenShare = tuning.greenShare ?? model.halationGreenShare
        let k =
            layerReturn(amount: amount, backing: backing, greenShare: greenShare, maxReturn: maxReturn)
            * pow(2, tuning.returnGainStops)
        return [CIVector(k, w: 0)] + model.inverseSensitivityRows
    }

    /// The working grid's pitch for `tuning`: `pitch`, coarsened when the tuned support would need more than
    /// `maximumTunedKernelRadius` taps on it.
    static func tunedWorkingPitch(_ pitch: Double, tuning: HalationTuning) -> Double {
        max(pitch, tuning.supportRadiusMillimetres / (Double(maximumTunedKernelRadius) - 0.5))
    }

    /// `kernelWeights(pitchMillimetres:)` for the tuned profile (base thickness, forward exponent) and support, at most
    /// `maximumTunedKernelRadius` taps, in a small cache of its own so the approved weights' cache stays untouched.
    static func tunedKernelWeights(pitchMillimetres pitch: Double, tuning: HalationTuning) -> KernelWeights {
        let (support, thickness, exponent) = (tuning.supportRadiusMillimetres, tuning.baseThicknessMillimetres, tuning.forwardExponent)
        let key = TunedKernelKey(pitch: pitch, thickness: thickness, exponent: exponent, support: support)
        return tunedWeightCache.weights(for: key) {
            integratedWeights(
                pitchMillimetres: pitch, radius: min(Int((support / pitch + 0.5).rounded(.up)), maximumTunedKernelRadius),
                supportRadiusMillimetres: support
            ) { profile(radiusMillimetres: $0, baseThicknessMillimetres: thickness, forwardExponent: exponent) }
        }
    }

    /// Tuned kernels held; for tests.
    static var tunedKernelCacheCount: Int { tunedWeightCache.count }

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
    /// `halationGlowGrid` under the lab's `tuning`: the same graph, with a `measured` map too, with the tuned
    /// clipped-highlight evidence, frame width, working grid and kernel.
    func tunedHalationGlowGrid(
        of scene: CIImage, model: FilmModel, saturation: Double, estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?,
        measured: MeasuredHighlights?, pitch: Double, tuning: HalationTuning
    ) throws -> HalationGlow {
        let tuned = try estimate.map {
            (
                energy: Halation.tunedHighlightEnergy($0.energy, tuning: tuning),
                highlights: ClippedHighlights(
                    light: try tunedClippedLight($0.highlights.light, tuning: tuning), surround: $0.highlights.surround,
                    fullSizeLight: $0.highlights.fullSizeLight, colorMixer: $0.highlights.colorMixer)
            )
        }
        let source = try glowSource(
            of: scene, model: model, saturation: saturation, estimate: tuned, measured: measured,
            lit: Halation.tunedLitArgument(tuning))
        let extent = scene.extent
        // Film-plane millimetres per pixel over the tuned frame width; the glow only, so `millimetresPerPixel(longEdge:)`
        // keeps the engine's frame for everything else.
        return try convolvedOnFilm(
            source, pixelPitch: tuning.frameWidthMillimetres / max(extent.width, extent.height),
            workingPitch: Halation.tunedWorkingPitch(pitch, tuning: tuning)
        ) { Halation.tunedKernelWeights(pitchMillimetres: $0, tuning: tuning) }
    }

    /// The clipped light `light` with its soft-clip share (alpha, `highlightClippedLight`) taken again under the tuned
    /// soft-clip stops and hard-clip range; `light` itself at the approved ones. The approved kernel reads its colour
    /// whole (`Halation.wholeClippedLight`). A preview's measured light is resized, so there the share is taken from
    /// each resized pixel's mixed colour, not per full-size pixel as the approved share is: an approximation, lab only (MOV-196).
    func tunedClippedLight(_ light: CIImage, tuning: HalationTuning) throws -> CIImage {
        let soft = Halation.tunedSoftClipArgument(tuning)
        guard soft != Halation.softClipArgument else { return light }
        return try run(
            highlightClippedLight, light.extent,
            [light.settingAlphaOne(in: light.extent), CIVector(Halation.wholeClippedLight), CIVector(soft)])
    }
}

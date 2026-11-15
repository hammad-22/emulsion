import CoreImage
import simd

/// A light leak (`Adjustments.lightLeak`): stray light fogging the film from its edges, added to the exposed scene as
/// extra layer exposure, so the layers saturate in order (deep red, orange, yellow, near white). The mechanism is
/// real; the shapes, sizes and colour are artistic. The kernel `lightLeak` mirrors this; names match. See
/// docs/ENGINE.md, "Light leak".
enum LightLeak {
    /// The core's red-layer exposure at amount 1, in stops over mid-gray; artistic: it burns to near white.
    static let peakStops = 7.0
    /// The leak light's layer exposure (red, green, blue), relative; artistic, by eye against the owner's leak frames.
    static let layerExposureRatio = SIMD3<Double>(1, 0.30, 0.08)
    /// Variations are whole numbers below this, exact in the kernel's floats (2^24).
    static let variationCount = 1 << 24

    /// The shapes the variation picks: an edge glow alone, door-gap bands, or end-of-roll fog; artistic shares.
    static let edgeGlowOnlyShare = 0.5, bandShare = 0.3
    /// Chance that bands or fog come with an edge glow too; artistic.
    static let extraEdgeGlowChance = 0.5
    /// Edge glow: core share of the peak and falloff length (short sides, e-folding); artistic.
    static let edgeAmplitude = 0.25...0.6
    static let edgeWidth = 0.015...0.05
    /// Edge glow's slow variation along the edge: value-noise cells per long side and its lowest share; artistic.
    static let edgeNoiseCells = 4.0
    static let edgeVariationFloor = 0.25
    /// Bands across the film: centres and half widths (long sides) and core shares of the peak; artistic.
    static let bandCentre = 0.1...0.9
    static let bandHalfWidth = 0.025...0.1
    static let bandAmplitude = 0.04...0.2
    static let maximumBands = 3
    /// Band edges wobble by this share of the half width, over value-noise cells per short side; artistic.
    static let bandWobble = 0.3
    static let bandNoiseCells = 3.0
    /// A band's share of its strength mid-film (it is strongest at the film edges, where the light enters); artistic.
    static let bandCentreFloor = 0.5
    /// Fog from one end: depth (long sides), core share of the peak; artistic.
    static let fogDepth = 0.2...0.5
    static let fogAmplitude = 0.5...1.0
    /// Fog falls this many stops from the edge to its boundary, then a stop per this many long sides; artistic.
    static let fogGradientStops = 2.0
    static let fogEdgeStopWidth = 0.012
    /// The fog boundary's raggedness (share of its depth), over value-noise cells per short side; artistic.
    static let fogRaggedness = 0.25
    static let fogNoiseCells = 5.0

    /// Value-noise lanes: one per edge, per band and per fog octave, then the shape parameters.
    enum Lane: UInt32 { case nearEdge, farEdge, band0, band1, band2, fog, fogDetail, parameters }

    /// The shapes of one variation, in frame coordinates (t along the film, the long axis; s across it).
    struct Shape: Equatable {
        /// (near-edge core, far-edge core, falloff length in short sides); a core of 0 is no glow there.
        var edge = SIMD3<Double>.zero
        /// (centre, half width, core) per band, in long sides; a core of 0 is no band.
        var bands = [SIMD3<Double>](repeating: .zero, count: LightLeak.maximumBands)
        /// (core, entering end: 0 or 1, depth in long sides); a core of 0 is no fog.
        var fog = SIMD3<Double>.zero

        init(variation: Int) {
            var draws: Int32 = 0
            func draw() -> Double {
                defer { draws += 1 }
                return LightLeak.hash(draws, lane: .parameters, variation: variation)
            }
            func pick(_ range: ClosedRange<Double>) -> Double { range.lowerBound + (range.upperBound - range.lowerBound) * draw() }
            let kind = draw()
            let fogFrom = LightLeak.edgeGlowOnlyShare + LightLeak.bandShare
            if kind >= fogFrom {
                fog = SIMD3(pick(LightLeak.fogAmplitude), draw() < 0.5 ? 0 : 1, pick(LightLeak.fogDepth))
            } else if kind >= LightLeak.edgeGlowOnlyShare {
                let count = 1 + min(Int(draw() * Double(LightLeak.maximumBands)), LightLeak.maximumBands - 1)
                for i in 0..<count {
                    bands[i] = SIMD3(pick(LightLeak.bandCentre), pick(LightLeak.bandHalfWidth), pick(LightLeak.bandAmplitude))
                }
            }
            guard kind < LightLeak.edgeGlowOnlyShare || draw() < LightLeak.extraEdgeGlowChance else { return }
            let sides = draw()
            let (near, far) = (sides < 2.0 / 3, sides >= 1.0 / 3)
            edge = SIMD3(near ? pick(LightLeak.edgeAmplitude) : 0, far ? pick(LightLeak.edgeAmplitude) : 0, pick(LightLeak.edgeWidth))
        }
    }

    /// Red-layer exposure of the core (field 1) at `amount`: 0.18·(2^(peakStops·amount) − 1), so 0 is no leak.
    static func peakExposure(amount: Double) -> Double { 0.18 * (pow(2, peakStops * amount) - 1) }

    /// Linear P3 light of the core at `amount`: through `model`'s inverse sensitivity, so its layer exposures come
    /// out in `layerExposureRatio` (before the Color control's saturation).
    static func light(for model: FilmModel, amount: Double) -> SIMD3<Double> {
        model.inverseSensitivity * (layerExposureRatio * peakExposure(amount: amount))
    }

    /// The leak's share of the peak at frame point (t, s), each 0…1 over the frame (kernel `lightLeakField`).
    static func field(at point: SIMD2<Double>, shape: Shape, variation: Int) -> Double {
        let (t, s) = (point.x, point.y)
        func noise(_ x: Double, _ lane: Lane) -> Double { valueNoise(x, lane: lane, variation: variation) }
        var f = 0.0
        for (core, distance, lane) in [(shape.edge.x, s, Lane.nearEdge), (shape.edge.y, 1 - s, .farEdge)] where core > 0 {
            f += core * exp(-distance / shape.edge.z) * mix(edgeVariationFloor, 1, noise(t * edgeNoiseCells, lane))
        }
        for (band, lane) in zip(shape.bands, [Lane.band0, .band1, .band2]) where band.z > 0 {
            let wobble = (noise(s * bandNoiseCells, lane) - 0.5) * 2 * bandWobble * band.y
            let x = abs(t - band.x - wobble) / band.y
            let across = mix(bandCentreFloor, 1, (2 * s - 1) * (2 * s - 1))
            f += band.z * exp2(-x * x * x * x) * across
        }
        if shape.fog.x > 0 {
            let x = shape.fog.y < 0.5 ? t : 1 - t
            let ragged = noise(s * fogNoiseCells, .fog) * (2.0 / 3) + noise(s * fogNoiseCells * 3, .fogDetail) / 3
            let boundary = shape.fog.z * (1 + fogRaggedness * 2 * (ragged - 0.5))
            f += shape.fog.x * exp2(-fogGradientStops * min(x, boundary) / boundary - max(x - boundary, 0) / fogEdgeStopWidth)
        }
        return f
    }

    /// Frame point (t along the long axis, s across) of normalized image point `u` (0…1 over x and y).
    static func framePoint(_ u: SIMD2<Double>, width: Double, height: Double) -> SIMD2<Double> {
        width >= height ? u : SIMD2(u.y, u.x)
    }

    /// Value noise along `x`: smoothstep between hashed lattice values (kernel `lightLeakNoise`).
    static func valueNoise(_ x: Double, lane: Lane, variation: Int) -> Double {
        let i = x.rounded(.down)
        let t = x - i
        let a = hash(Int32(i), lane: lane, variation: variation)
        let b = hash(Int32(i) + 1, lane: lane, variation: variation)
        return mix(a, b, t * t * (3 - 2 * t))
    }

    /// Uniform 0…1 of lattice point `i` in `lane` (kernel `lightLeakHash`).
    static func hash(_ i: Int32, lane: Lane, variation: Int) -> Double {
        Double(pcg4d(SIMD4(UInt32(bitPattern: i), UInt32(variation), lane.rawValue, hashKey)).x) / 4_294_967_296
    }

    /// Keeps the leak's hashes apart from the grain's ("Leak" in ASCII).
    static let hashKey: UInt32 = 0x4C65_616B

    /// pcg4d (Jarzynski and Olano, JCGT 9(3), 2020), the kernels' integer hash.
    static func pcg4d(_ input: SIMD4<UInt32>) -> SIMD4<UInt32> {
        var v = input &* 1_664_525 &+ 1_013_904_223
        v.x &+= v.y &* v.w
        v.y &+= v.z &* v.x
        v.z &+= v.x &* v.y
        v.w &+= v.y &* v.z
        v ^= v &>> 16
        v.x &+= v.y &* v.w
        v.y &+= v.z &* v.x
        v.z &+= v.x &* v.y
        v.w &+= v.y &* v.z
        return v
    }

    /// The kernel's arguments after the scene: frame, (light, variation), edge, three bands, fog.
    static func kernelArguments(extent: CGRect, model: FilmModel, amount: Double, variation: Int) -> [CIVector] {
        let shape = Shape(variation: variation)
        return [CIVector(cgRect: extent), CIVector(light(for: model, amount: amount), w: Double(variation)), CIVector(shape.edge, w: 0)]
            + shape.bands.map { CIVector($0, w: 0) } + [CIVector(shape.fog, w: 0)]
    }

    private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
}

extension Kernels {
    /// `scene` (working space) with the light leak of `amount` and `variation` added (kernel `lightLeak`).
    func lightLeaked(_ scene: CIImage, model: FilmModel, amount: Double, variation: Int) throws -> CIImage {
        try run(
            lightLeak, scene.extent,
            [scene] + LightLeak.kernelArguments(extent: scene.extent, model: model, amount: amount, variation: variation))
    }
}

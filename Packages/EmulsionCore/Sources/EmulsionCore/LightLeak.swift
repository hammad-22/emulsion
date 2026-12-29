import CoreImage
import simd

/// A light leak (`Adjustments.lightLeak`): stray light reaching the film through a gap, added to the exposed scene as
/// layer exposure, so the film's own response colours it. Each leak is a few `Record`s drawn from the `causes` table
/// by the variation (LightLeak+Causes.swift); the kernel `lightLeak` evaluates them; names match. See docs/ENGINE.md,
/// "Light leak".
enum LightLeak {
    /// Mid-gray layer exposure: "stops over mid-gray" here count from it.
    static let midGrayExposure = 0.18
    /// Peak layer exposure: midGray·(2^(peakStops·amount^amountCurve) − 1). Artistic, calibrated against the owner's film:
    /// amount 1 reaches its cream cores and 0.6 saturates only small cores (docs/ENGINE.md).
    static let peakStops = 8.5
    static let amountCurve = 1.6
    /// Layer shares (red, green, blue) of each side's light, faint and strong; between them they follow the leak's own
    /// log exposure over `shareOnsetStops`. Artistic, calibrated: faint leaks expose red only (h 35°), strong ones
    /// reach yellow-cream (docs/ENGINE.md, "Light leak").
    static let shares: SideShares = [
        .back: (SIMD3(1, 0.04, 0.001), SIMD3(1, 0.45, 0.05)),
        .front: (SIMD3(1, 0.9, 0.75), SIMD3(1, 0.9, 0.75)),
        .piped: (SIMD3(1, 0.02, 0.001), SIMD3(1, 0.05, 0.001)),
    ]
    typealias SideShares = [Side: (faint: SIMD3<Double>, strong: SIMD3<Double>)]
    /// Black-and-white film has one layer, exposed the same from every side.
    private static let singleLayerShares = SideShares(uniqueKeysWithValues: Side.allCases.map { ($0, (.one, .one)) })

    static func shares(on model: FilmModel) -> SideShares { model.isMonochrome ? singleLayerShares : shares }

    /// Stops over mid-gray of a side's own exposure over which its shares go from faint to strong. Artistic, calibrated
    /// against the owner's film (the leak colours' progression, docs/ENGINE.md).
    static let shareOnsetStops = 1.0...4.0
    /// Variations are whole numbers below this, exact in the kernel's floats (2^24).
    static let variationCount = 1 << 24
    /// At most this many records per leak (the kernel's fixed loop).
    static let maximumRecords = 4
    /// Exposure penumbra per mm of the visible (10–90%) edge the causes give: the film's log response shows a smoothstep
    /// ramp in exposure about this many times narrower. Artistic, calibrated against the edge widths measured on the
    /// owner's film (strong bands; docs/ENGINE.md, "Light leak").
    static let penumbraPerVisibleMillimetre = 5.0
    /// The smallest penumbra the kernel takes, mm (a smoothstep needs two distinct edges).
    static let minimumPenumbraMillimetres = 0.01
    /// Ragged boundaries are a displaced line: the boundary's depth moves by 1D value-noise octaves along it, at these
    /// wavelengths (mm, times the record's scale) and weights, times the record's amplitude. Each line across the
    /// boundary crosses it once, so the fog is one body with no holes or islands. Flat and finely jagged like the
    /// owner's start-of-roll fog: weak long octaves, small fine ones; artistic.
    /// The middle octaves stay weak: strong 1–2.5 mm octaves drew saw-tooth wedges into the edge.
    static let raggedWavelengths: [Double] = [16, 6, 2.5, 1, 0.4]
    static let raggedWeights: [Double] = [0.35, 0.3, 0.12, 0.08, 0.06]
    /// The hard edge's penumbra varies along the seam at this wavelength, mm; artistic.
    static let hardnessWavelength = 8.0
    /// Mild variation along a seam: value-noise cells per mm; artistic.
    static let seamCellsPerMillimetre = 0.12

    /// How the light reaches the layers: from behind the base (red first), from the front, or piped along the base.
    enum Side: Double, CaseIterable {
        case back = 0
        case front = 1
        case piped = 2
    }

    /// The leak's shares of the peak at frame point `p` (mm), per side (back, front, piped), each record's soft-limited
    /// against its ceiling at the peak exposure `peak` (kernel `lightLeak`). Records with a ceiling combine as a union
    /// under their side's highest ceiling C: C·(1 − Π(1 − E_i/C)), so one record is unchanged and overlapping records stay
    /// under C (see-through for the sum); the rest add.
    static func field(at p: SIMD2<Double>, records: [Record], variation: Int, peak: Double) -> SIMD3<Double> {
        var ceiling = SIMD3<Double>.zero
        for r in records where r.strength > 0 { ceiling[Int(r.side.rawValue)] = max(ceiling[Int(r.side.rawValue)], r.ceilingExposure) }
        var added = SIMD3<Double>.zero
        var unlit = SIMD3<Double>(repeating: 1)
        for r in records where r.strength > 0 {
            let v = recordField(at: p, record: r, variation: variation, peak: peak)
            let side = Int(r.side.rawValue)
            if r.ceilingExposure > 0, peak > 0 { unlit[side] *= 1 - peak * v / ceiling[side] } else { added[side] += v }
        }
        return added + ceiling * (1 - unlit) / max(peak, 1e-30)
    }

    /// One record's share of the peak at `p`, soft-limited against its ceiling (kernel `lightLeakRecord`).
    static func recordField(at p: SIMD2<Double>, record r: Record, variation: Int, peak: Double) -> Double {
        let along = dot(p, tangent(r.normal))
        var d = dot(p, r.normal) - r.offset
        let undisplaced = d
        if r.ragged > 0 { d += boundaryDisplacement(along: along, record: r, variation: variation) }
        // Wrapped opposite the band's middle, so both penumbras stay whole.
        if r.period > 0 { d -= r.period * ((d - r.width / 2) / r.period + 0.5).rounded(.down) }
        var penumbra = r.penumbra
        if r.penumbraVariation > 0 {
            let n = valueNoise(along / hardnessWavelength, lane: hardnessLane + UInt32(r.lane), variation: variation)
            penumbra *= 1 + r.penumbraVariation * 2 * (n - 0.5)
        }
        var e: Double
        if r.spot {
            let radius = simd_length(SIMD2(undisplaced - r.width / 2, along - r.alongCentre))
            e = 1 - smoothstep(r.width / 2 - r.tailPenumbra / 2, r.width / 2 + r.tailPenumbra / 2, radius)
        } else {
            e = smoothstep(-penumbra / 2, penumbra / 2, d)
            if r.width > 0 { e *= 1 - smoothstep(r.width - r.tailPenumbra / 2, r.width + r.tailPenumbra / 2, d) }
        }
        let body = r.period > 0 ? d : undisplaced
        e *= exp2(-r.fallPerMillimetre * abs(r.source - body))
        if r.alongHalfWidth > 0 {
            let half = r.alongHalfWidth + r.fan * max(r.source - body, 0)
            e *= 1 - smoothstep(half - r.alongSoftness / 2, half + r.alongSoftness / 2, abs(along - r.alongCentre))
        }
        if r.alongFall != 0 {
            e *= exp2(-abs(r.alongFall) * max(0, (along - r.alongStart) * (r.alongFall > 0 ? 1 : -1)))
        }
        if r.seamVariation > 0 {
            e *= 1 - r.seamVariation * valueNoise(along * seamCellsPerMillimetre, lane: seamLane + UInt32(r.lane), variation: variation)
        }
        var v = r.strength * e
        if r.ceilingExposure > 0 { v /= 1 + peak * v / r.ceilingExposure }
        return v
    }

    /// How far a ragged record's boundary moves at `along` (mm): a function of `along` only, so a line across the
    /// boundary crosses it once (kernel `lightLeakBoundary`).
    static func boundaryDisplacement(along: Double, record r: Record, variation: Int) -> Double {
        raggedWavelengths.indices.reduce(0) { total, octave in
            let wavelength = raggedWavelengths[octave] * r.raggedScale
            let n = valueNoise(along / wavelength, lane: boundaryLane + UInt32(8 * r.lane + octave), variation: variation)
            return total + r.ragged * raggedWeights[octave] * 2 * (n - 0.5)
        }
    }

    /// Red-layer exposure of the peak at `amount`, so 0 is no leak.
    static func peakExposure(amount: Double) -> Double { midGrayExposure * (pow(2, peakStops * pow(amount, amountCurve)) - 1) }

    /// Layer exposure of each side's field `f` at `amount`: red the field's share of the peak, green and blue its
    /// shares, which follow the side's own log exposure (kernel `leakLayerExposure`).
    static func layerExposure(_ f: SIMD3<Double>, amount: Double, shares: SideShares = Self.shares) -> SIMD3<Double> {
        let peak = peakExposure(amount: amount)
        return Side.allCases.reduce(SIMD3<Double>.zero) { total, side in
            let exposure = peak * f[Int(side.rawValue)]
            guard exposure > 0, let pair = shares[side] else { return total }
            let t = smoothstep(shareOnsetStops.lowerBound, shareOnsetStops.upperBound, log2(exposure / midGrayExposure))
            return total + exposure * (pair.faint + (pair.strong - pair.faint) * t)
        }
    }

    /// Linear P3 light that exposes the layers by `layerExposure`, through `model`'s inverse sensitivity.
    static func light(_ f: SIMD3<Double>, for model: FilmModel, amount: Double) -> SIMD3<Double> {
        model.inverseSensitivity * layerExposure(f, amount: amount, shares: shares(on: model))
    }

    /// Frame point in mm (long axis first) of normalized image point `u` (0…1 over x and y).
    static func framePoint(_ u: SIMD2<Double>, width: Double, height: Double) -> SIMD2<Double> {
        let aspect = min(width, height) / max(width, height)
        let t = width >= height ? u : SIMD2(u.y, u.x)
        return SIMD2(t.x * FilmLook.frameWidthMillimetres, t.y * FilmLook.frameWidthMillimetres * aspect)
    }

    /// Value noise along `x`: smoothstep between hashed lattice values (kernel `lightLeakNoise`).
    static func valueNoise(_ x: Double, lane: UInt32, variation: Int) -> Double {
        let i = x.rounded(.down)
        let a = hash(Int32(i), lane: lane, variation: variation)
        let b = hash(Int32(i) + 1, lane: lane, variation: variation)
        return a + (b - a) * smoothstep(0, 1, x - i)
    }

    /// Lanes: seams `seamLane` + record, edge hardness `hardnessLane` + record, the draws `parameterLane`, boundary
    /// octaves `boundaryLane` + 8·record + octave.
    static let seamLane: UInt32 = 16
    static let hardnessLane: UInt32 = 24
    static let boundaryLane: UInt32 = 32
    static let parameterLane: UInt32 = 31

    /// Uniform 0…1 of lattice point `i` in `lane` (kernel `lightLeakHash`).
    static func hash(_ i: Int32, lane: UInt32, variation: Int) -> Double {
        Double(pcg4d(SIMD4(UInt32(bitPattern: i), UInt32(variation), lane, lightLeakHashKey)).x) / 4_294_967_296
    }

    /// Keeps the leak's hashes apart from the grain's ("Leak" in ASCII).
    static let lightLeakHashKey: UInt32 = 0x4C65_616B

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

    private static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double { FilmModel.smoothstep(a, b, x) }

    /// The kernel's arguments after the scene: frame; the inverse sensitivity's rows (row 0 w: the peak exposure, row 1
    /// w: the variation); faint and strong shares of the back, front and piped sides; the onset stops; six rows per
    /// record.
    static func kernelArguments(extent: CGRect, model: FilmModel, amount: Double, variation: Int) -> [CIVector] {
        let aspect = min(extent.width, extent.height) / max(extent.width, extent.height)
        let records = records(variation: variation, aspect: aspect)
        let padded = records + Array(repeating: Record(), count: maximumRecords - records.count)
        let inverse = (0..<3).map {
            SIMD3(model.inverseSensitivity[0][$0], model.inverseSensitivity[1][$0], model.inverseSensitivity[2][$0])
        }
        let shares = shares(on: model)
        let shareRows = Side.allCases.flatMap { side -> [CIVector] in
            let pair = shares[side] ?? (.zero, .zero)
            return [CIVector(pair.faint, w: 0), CIVector(pair.strong, w: 0)]
        }
        return [
            CIVector(cgRect: extent), CIVector(inverse[0], w: peakExposure(amount: amount)), CIVector(inverse[1], w: Double(variation)),
            CIVector(inverse[2], w: 0),
        ] + shareRows + [CIVector(x: shareOnsetStops.lowerBound, y: shareOnsetStops.upperBound, z: 0, w: 0)]
            + padded.flatMap(\.rows).map { CIVector($0) }
    }
}

extension Kernels {
    /// `scene` (working space) with the light leak of `amount` and `variation` added (kernel `lightLeak`).
    func lightLeaked(_ scene: CIImage, model: FilmModel, amount: Double, variation: Int) throws -> CIImage {
        try run(
            lightLeak, scene.extent,
            [scene] + LightLeak.kernelArguments(extent: scene.extent, model: model, amount: amount, variation: variation))
    }
}

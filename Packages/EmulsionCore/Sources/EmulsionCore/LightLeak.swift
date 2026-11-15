import CoreImage
import simd

/// A light leak (`Adjustments.lightLeak`): stray light reaching the film through a gap, added to the exposed scene as
/// layer exposure, so the film's own response colours it. Each leak is a few `Record`s drawn from the `causes` table
/// by the variation; the kernel `lightLeak` evaluates them; names match. See docs/ENGINE.md, "Light leak".
enum LightLeak {
    /// The frame's long side: the owner's 135 frames, where the leaks were measured.
    static let frameLongMillimetres = 36.0
    /// Peak layer exposure: 0.18·(2^(peakStops·amount^amountCurve) − 1); calibrated so amount 1 reaches the owner's
    /// cream cores and 0.6 saturates only small cores (docs/ENGINE.md).
    static let peakStops = 8.5
    static let amountCurve = 1.6
    /// Layer shares (red, green, blue) of each side's light, faint and strong; between them they follow the leak's own
    /// log exposure over `shareOnsetStops`. Artistic, calibrated: faint leaks expose red only (h 35°), strong ones
    /// reach yellow-cream (docs/ENGINE.md, "Light leak").
    static let shares: [Side: (faint: SIMD3<Double>, strong: SIMD3<Double>)] = [
        .back: (SIMD3(1, 0.04, 0.001), SIMD3(1, 0.45, 0.05)),
        .front: (SIMD3(1, 0.9, 0.75), SIMD3(1, 0.9, 0.75)),
        .piped: (SIMD3(1, 0.02, 0.001), SIMD3(1, 0.05, 0.001)),
    ]
    /// Stops over mid-gray of a side's own exposure over which its shares go from faint to strong.
    static let shareOnsetStops = 1.0...4.0
    /// Variations are whole numbers below this, exact in the kernel's floats (2^24).
    static let variationCount = 1 << 24
    /// At most this many records per leak (the kernel's fixed loop).
    static let maximumRecords = 4
    /// Exposure penumbra per mm of the visible (10–90%) edge the causes give: the film's log response shows a smoothstep
    /// ramp in exposure about this many times narrower; calibrated on strong bands (docs/ENGINE.md, "Light leak").
    static let penumbraPerVisibleMillimetre = 5.0
    /// The smallest penumbra the kernel takes, mm (a smoothstep needs two distinct edges).
    static let minimumPenumbraMillimetres = 0.01
    /// Ragged boundaries: 2D value-noise octaves at these wavelengths (mm), sampled along and across the boundary, and
    /// their weights; isotropic, so no streaks. Calibrated to the owner's fog (docs/ENGINE.md, "Light leak").
    static let raggedWavelengths: [Double] = [6, 3, 1.5, 0.75]
    static let raggedWeights: [Double] = [0.5, 0.8, 0.6, 0.35]
    /// The boundary's large-scale swell: 1D value noise along it at these wavelengths (mm) and weights, times the
    /// record's ragged amplitude and `raggedSwellShare`; gentle slopes, so no streaks.
    static let raggedSwellWavelengths: [Double] = [15, 7]
    static let raggedSwellWeights: [Double] = [1, 0.5]
    static let raggedSwellShare = 0.7
    /// The 2D displacement fades away from the boundary over this many mm (Gaussian), so the fog's body has no islands; it
    /// moves only the hard edge, not the brightness fall, so the body stays smooth.
    static let raggedReachMillimetres = 5.0
    /// Mild variation along a seam: value-noise cells per mm; artistic.
    static let seamCellsPerMillimetre = 0.12

    /// How the light reaches the layers: from behind the base (red first), from the front, or piped along the base.
    enum Side: Double, CaseIterable {
        case back = 0
        case front = 1
        case piped = 2
    }

    /// Where a cause's light comes from: an edge of the frame, or a band (or spot) across the film.
    enum Entry { case longEdge, end, acrossFilm }

    /// One cause of a leak: geometry and strength as ranges the variation draws from; artistic unless noted.
    struct Cause {
        let name: String
        let weight: Double
        /// Plausible only this close to either end of the roll (position 0…1); nil: anywhere.
        var rollEnds: Double? = nil
        let side: Side
        let entry: Entry
        /// The hard edge's visible 10–90% width, mm (measured on the owner's leaks: 0.8–2.3 mm).
        let penumbra: ClosedRange<Double>
        /// Depth of the lit region from the entering edge, mm, or a band's width.
        let depth: ClosedRange<Double>
        /// A band's far edge penumbra as a share of its width (its soft tail); 0: no far edge.
        var tailShare = 0.0
        /// Fall over the whole depth, stops: from the source edge (edge causes) or from the hard edge (bands).
        var fallStops: ClosedRange<Double> = 0...0
        var strength: ClosedRange<Double>
        /// Window along the boundary (half width, mm) and how it widens per mm from the source; nil: the whole edge.
        var alongHalfWidth: ClosedRange<Double>? = nil
        var fan: ClosedRange<Double> = 0...0
        /// Ragged boundary amplitude, mm: about 0.26 mm of boundary SD per unit (the owner's fog: ±3.3 mm).
        var ragged: ClosedRange<Double> = 0...0
        /// Repeat along the film from a wound roll's circumference, π·d for a roll diameter d in mm; nil: none.
        var rollDiameter: ClosedRange<Double>? = nil
        var seamVariation = 0.0
        /// Strength falls by this many stops from the start to the end of the roll (wraps deeper in a wound roll).
        var rollDepthStops = 0.0
    }

    /// The causes, artistic geometry except the measured penumbras, band widths and fog roughness (docs/ENGINE.md).
    static let causes: [Cause] = [
        Cause(
            name: "gate seal", weight: 0.25, side: .back, entry: .longEdge, penumbra: 0.8...2.3, depth: 2...4, fallStops: 6...9,
            strength: 0.3...0.8, alongHalfWidth: 2...6, fan: 0.2...0.6, seamVariation: 0.3),
        Cause(
            name: "back not closed", weight: 0.12, side: .back, entry: .longEdge, penumbra: 2...4, depth: 5...9, fallStops: 7...9,
            strength: 0.3...0.6, seamVariation: 0.3),
        Cause(
            name: "wound roll", weight: 0.25, side: .back, entry: .acrossFilm, penumbra: 0.8...2.3, depth: 4...9, tailShare: 0.5,
            fallStops: 2...4, strength: 0.12...0.35, rollDiameter: 11...22, rollDepthStops: 3),
        Cause(
            name: "loading band", weight: 1.2, rollEnds: 0.08, side: .back, entry: .acrossFilm, penumbra: 1.3...2.3, depth: 12...16,
            tailShare: 0.5, fallStops: 3...5, strength: 0.15...0.35),
        Cause(
            name: "loading fog", weight: 0.8, rollEnds: 0.08, side: .back, entry: .end, penumbra: 0.9...1.2, depth: 7.2...18,
            fallStops: 2.5...4, strength: 0.9...1.3, ragged: 7...9),
        Cause(
            name: "base piping", weight: 0.2, side: .piped, entry: .longEdge, penumbra: 0.01...0.02, depth: 0.1...0.3, strength: 0.01...0.04
        ),
        Cause(
            name: "front pinhole", weight: 0.05, side: .front, entry: .acrossFilm, penumbra: 0.3...0.5, depth: 1.5...4, tailShare: 1,
            strength: 0.02...0.06, alongHalfWidth: 1...2.5),
    ]
    /// A thin piping rim joins other causes this often; artistic.
    static let pipingRimChance = 0.35
    /// The loading cause adds a second band this often (the owner's start-of-roll frame has two); artistic.
    static let secondBandChance = 0.5

    /// One evaluated cause: `rows` are the kernel's five float4s (docs/ENGINE.md, "Light leak").
    struct Record: Equatable {
        /// The cause it was drawn from (not a kernel argument).
        var cause = ""
        /// Unit normal (frame mm, along an axis), boundary offset `c` (d = n·p − c, lit where d > 0) and the hard edge's
        /// penumbra; the along-boundary coordinate is p·(|n.y|, |n.x|).
        var normal = SIMD2<Double>(0, 1), offset = 0.0, penumbra = minimumPenumbraMillimetres
        /// Band width (0: none), fall (stops per mm away from `source`), the brightest d, strength.
        var width = 0.0, fallPerMillimetre = 0.0, source = 0.0, strength = 0.0
        /// Window along the boundary: centre and half width (0: none) in mm, widening per mm from the source.
        var alongCentre = 0.0, alongHalfWidth = 0.0, fan = 0.0
        /// Ragged amplitude per octave (mm), repeat period (mm, 0: none), seam variation, side, noise lane.
        var ragged = 0.0, period = 0.0, seamVariation = 0.0, side = Side.back, lane = 0
        /// The far edge's penumbra (a band's soft tail).
        var tailPenumbra = 0.0

        var rows: [SIMD4<Double>] {
            [
                SIMD4(normal.x, normal.y, offset, penumbra), SIMD4(width, fallPerMillimetre, source, strength),
                SIMD4(alongCentre, alongHalfWidth, fan, ragged), SIMD4(period, seamVariation, side.rawValue, Double(lane)),
                SIMD4(tailPenumbra, 0, 0, 0),
            ]
        }
    }
    static let rowsPerRecord = 5

    /// The records of `variation` for a frame of `aspect` (short side over long side).
    static func records(variation: Int, aspect: Double) -> [Record] {
        var draws: Int32 = 0
        func draw() -> Double {
            defer { draws += 1 }
            return hash(draws, lane: parameterLane, variation: variation)
        }
        func pick(_ range: ClosedRange<Double>) -> Double { range.lowerBound + (range.upperBound - range.lowerBound) * draw() }
        let roll = draw()
        let nearEnd = { (cause: Cause) in cause.rollEnds.map { roll < $0 || roll > 1 - $0 } ?? true }
        let candidates = causes.filter(nearEnd)
        var choice = draw() * candidates.map(\.weight).reduce(0, +)
        let cause =
            candidates.first {
                choice -= $0.weight
                return choice < 0
            } ?? candidates[candidates.count - 1]
        let frame = SIMD2(frameLongMillimetres, frameLongMillimetres * aspect)
        var records = [record(cause, frame: frame, roll: roll, lane: 0, pick: pick, draw: draw)]
        if cause.name == "loading band", draw() < secondBandChance {
            records.append(record(cause, frame: frame, roll: roll, lane: 1, pick: pick, draw: draw))
        }
        if cause.name != "base piping", draw() < pipingRimChance, let piping = causes.first(where: { $0.name == "base piping" }) {
            records.append(record(piping, frame: frame, roll: roll, lane: records.count, pick: pick, draw: draw))
        }
        return Array(records.prefix(maximumRecords))
    }

    /// `cause` drawn into a record on a frame `frame` mm (long, short).
    private static func record(
        _ cause: Cause, frame: SIMD2<Double>, roll: Double, lane: Int, pick: (ClosedRange<Double>) -> Double, draw: () -> Double
    ) -> Record {
        var r = Record()
        r.cause = cause.name
        r.penumbra = max(pick(cause.penumbra) * penumbraPerVisibleMillimetre, minimumPenumbraMillimetres)
        r.strength = pick(cause.strength) * pow(2, -cause.rollDepthStops * roll)
        r.side = cause.side
        r.lane = lane
        r.seamVariation = cause.seamVariation
        r.ragged = pick(cause.ragged)
        let depth = pick(cause.depth)
        r.fallPerMillimetre = pick(cause.fallStops) / depth
        switch cause.entry {
        case .longEdge, .end:
            // Inward normal m from the entering edge at m·p = e0; the light comes from the edge: n = −m, source d = depth.
            let alongFilm = cause.entry == .end
            let far = draw() < 0.5
            let m = alongFilm ? SIMD2<Double>(far ? -1 : 1, 0) : SIMD2<Double>(0, far ? -1 : 1)
            let e0 = far ? -(alongFilm ? frame.x : frame.y) : 0
            r.normal = -m
            r.offset = -(e0 + depth)
            r.source = depth
            if let half = cause.alongHalfWidth {
                r.alongHalfWidth = pick(half)
                r.alongCentre = pick(0.15...0.85) * (alongFilm ? frame.y : frame.x)
                r.fan = pick(cause.fan)
            }
        case .acrossFilm:
            // A band (or a spot, with a window) across the film from x = offset, brightest at its hard edge and fading
            // across its width; a wound roll repeats it every π·d. One band starts inside the frame.
            r.normal = SIMD2(1, 0)
            r.width = depth
            r.tailPenumbra = max(cause.tailShare * depth, r.penumbra)
            r.period = cause.rollDiameter.map { Double.pi * pick($0) } ?? 0
            r.offset = pick(0...1) * (frame.x - depth)
            r.source = 0
            if let half = cause.alongHalfWidth {
                r.alongHalfWidth = pick(half)
                r.alongCentre = pick(0.1...0.9) * frame.y
            }
        }
        return r
    }

    /// The leak's shares of the peak at frame point `p` (mm), per side (back, front, piped) (kernel `lightLeakRecord`).
    static func field(at p: SIMD2<Double>, records: [Record], variation: Int) -> SIMD3<Double> {
        var f = SIMD3<Double>.zero
        for r in records where r.strength > 0 {
            let along = dot(p, SIMD2(abs(r.normal.y), abs(r.normal.x)))
            var d = dot(p, r.normal) - r.offset
            let undisplaced = d
            if r.ragged > 0 {
                for (octave, wavelength) in raggedSwellWavelengths.enumerated() {
                    let n = valueNoise(along / wavelength, lane: swellLane + UInt32(2 * r.lane + octave), variation: variation)
                    d += r.ragged * raggedSwellShare * raggedSwellWeights[octave] * 2 * (n - 0.5)
                }
                // Then sampled at the swollen (along, across) point: fingers are a level set of isotropic noise.
                let across = d
                let reach = exp2(-(across / raggedReachMillimetres) * (across / raggedReachMillimetres))
                for (octave, wavelength) in raggedWavelengths.enumerated() {
                    let n = valueNoise(SIMD2(along, across) / wavelength, lane: UInt32(4 * r.lane + octave), variation: variation)
                    d += r.ragged * reach * raggedWeights[octave] * 2 * (n - 0.5)
                }
            }
            // Wrapped opposite the band's middle, so both penumbras stay whole.
            if r.period > 0 { d -= r.period * ((d - r.width / 2) / r.period + 0.5).rounded(.down) }
            var e = smoothstep(-r.penumbra / 2, r.penumbra / 2, d)
            if r.width > 0 { e *= 1 - smoothstep(r.width - r.tailPenumbra / 2, r.width + r.tailPenumbra / 2, d) }
            let body = r.period > 0 ? d : undisplaced
            e *= exp2(-r.fallPerMillimetre * abs(r.source - body))
            if r.alongHalfWidth > 0 {
                let half = r.alongHalfWidth + r.fan * max(r.source - body, 0)
                let soft = max(r.penumbra, r.tailPenumbra) / 2
                e *= 1 - smoothstep(half - soft, half + soft, abs(along - r.alongCentre))
            }
            if r.seamVariation > 0 {
                e *= 1 - r.seamVariation * valueNoise(along * seamCellsPerMillimetre, lane: seamLane + UInt32(r.lane), variation: variation)
            }
            f[Int(r.side.rawValue)] += r.strength * e
        }
        return f
    }

    /// Red-layer exposure of the peak at `amount`, so 0 is no leak.
    static func peakExposure(amount: Double) -> Double { 0.18 * (pow(2, peakStops * pow(amount, amountCurve)) - 1) }

    /// Layer exposure of each side's field `f` at `amount`: red the field's share of the peak, green and blue its
    /// shares, which follow the side's own log exposure (kernel `leakLayerExposure`).
    static func layerExposure(_ f: SIMD3<Double>, amount: Double) -> SIMD3<Double> {
        let peak = peakExposure(amount: amount)
        return Side.allCases.reduce(SIMD3<Double>.zero) { total, side in
            let exposure = peak * f[Int(side.rawValue)]
            guard exposure > 0, let pair = shares[side] else { return total }
            let t = smoothstep(shareOnsetStops.lowerBound, shareOnsetStops.upperBound, log2(exposure / 0.18))
            return total + exposure * (pair.faint + (pair.strong - pair.faint) * t)
        }
    }

    /// Linear P3 light that exposes the layers by `layerExposure`, through `model`'s inverse sensitivity.
    static func light(_ f: SIMD3<Double>, for model: FilmModel, amount: Double) -> SIMD3<Double> {
        model.inverseSensitivity * layerExposure(f, amount: amount)
    }

    /// Frame point in mm (long axis first) of normalized image point `u` (0…1 over x and y).
    static func framePoint(_ u: SIMD2<Double>, width: Double, height: Double) -> SIMD2<Double> {
        let aspect = min(width, height) / max(width, height)
        let t = width >= height ? u : SIMD2(u.y, u.x)
        return SIMD2(t.x * frameLongMillimetres, t.y * frameLongMillimetres * aspect)
    }

    /// Value noise along `x`: smoothstep between hashed lattice values (kernel `lightLeakNoise`).
    static func valueNoise(_ x: Double, lane: UInt32, variation: Int) -> Double {
        let i = x.rounded(.down)
        let a = hash(Int32(i), lane: lane, variation: variation)
        let b = hash(Int32(i) + 1, lane: lane, variation: variation)
        return a + (b - a) * smoothstep(0, 1, x - i)
    }

    /// 2D value noise at `p`: smoothstep between the four hashed lattice values around it (kernel `lightLeakNoise2`).
    static func valueNoise(_ p: SIMD2<Double>, lane: UInt32, variation: Int) -> Double {
        let i = p.rounded(.down)
        let t = SIMD2(smoothstep(0, 1, p.x - i.x), smoothstep(0, 1, p.y - i.y))
        func h(_ dx: Int32, _ dy: Int32) -> Double { hash2(Int32(i.x) + dx, Int32(i.y) + dy, lane: lane, variation: variation) }
        let bottom = h(0, 0) + (h(1, 0) - h(0, 0)) * t.x
        let top = h(0, 1) + (h(1, 1) - h(0, 1)) * t.x
        return bottom + (top - bottom) * t.y
    }

    /// Uniform 0…1 of 2D lattice point (i, j) in `lane` (kernel `lightLeakHash2`).
    static func hash2(_ i: Int32, _ j: Int32, lane: UInt32, variation: Int) -> Double {
        Double(pcg4d(SIMD4(UInt32(bitPattern: i), UInt32(bitPattern: j), UInt32(variation), lane &+ hashKey)).x) / 4_294_967_296
    }

    /// Lanes: ragged octaves use 4·record + octave, swells `swellLane` + 2·record + octave, seams `seamLane` + record,
    /// the draws `parameterLane`.
    static let seamLane: UInt32 = 16
    static let swellLane: UInt32 = 20
    static let parameterLane: UInt32 = 31

    /// Uniform 0…1 of lattice point `i` in `lane` (kernel `lightLeakHash`).
    static func hash(_ i: Int32, lane: UInt32, variation: Int) -> Double {
        Double(pcg4d(SIMD4(UInt32(bitPattern: i), UInt32(variation), lane, hashKey)).x) / 4_294_967_296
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

    private static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double { FilmModel.smoothstep(a, b, x) }

    /// The kernel's arguments after the scene: frame; the inverse sensitivity's rows (row 0 w: the peak exposure, row 1
    /// w: the variation); faint and strong shares of the back, front and piped sides; the onset stops; five rows per
    /// record.
    static func kernelArguments(extent: CGRect, model: FilmModel, amount: Double, variation: Int) -> [CIVector] {
        let aspect = min(extent.width, extent.height) / max(extent.width, extent.height)
        let records = records(variation: variation, aspect: aspect)
        let padded = records + Array(repeating: Record(), count: maximumRecords - records.count)
        let inverse = (0..<3).map {
            SIMD3(model.inverseSensitivity[0][$0], model.inverseSensitivity[1][$0], model.inverseSensitivity[2][$0])
        }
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

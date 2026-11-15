import CoreImage
import simd

/// A light leak (`Adjustments.lightLeak`): stray light reaching the film through a gap, added to the exposed scene as
/// layer exposure, so the film's own response colours it. Each leak is a few `Record`s drawn from the `causes` table
/// by the variation; the kernel `lightLeak` evaluates them; names match. See docs/ENGINE.md, "Light leak".
enum LightLeak {
    /// The frame's long side: the owner's 135 frames, where the leaks were measured.
    static let frameLongMillimetres = 36.0
    /// Core layer exposure at amount 1, stops over mid-gray; calibrated: a cream core (L* 88) through the retention band.
    static let peakStops = 8.5
    /// Back-side light's layer exposure (red, green, blue); calibrated to the owner's leaks (docs/ENGINE.md).
    static let backLayerShares = SIMD3<Double>(1, 0.17, 0.003)
    /// Front-side light (through the lens side): near neutral; artistic.
    static let frontLayerShares = SIMD3<Double>(1, 0.9, 0.75)
    /// Light piped along the base to the frame edge, filtered on the way: deeper red; artistic (owner's lines h 26–39°).
    static let pipedLayerShares = SIMD3<Double>(1, 0.05, 0.001)
    /// Variations are whole numbers below this, exact in the kernel's floats (2^24).
    static let variationCount = 1 << 24
    /// At most this many records per leak (the kernel's fixed loop).
    static let maximumRecords = 4
    /// Exposure penumbra per mm of the visible (10–90%) edge the causes give: the film's log response shows a smoothstep
    /// ramp in exposure about this many times narrower; calibrated on strong bands (docs/ENGINE.md, "Light leak").
    static let penumbraPerVisibleMillimetre = 5.0
    /// The smallest penumbra the kernel takes, mm (a smoothstep needs two distinct edges).
    static let minimumPenumbraMillimetres = 0.01
    /// Ragged boundaries: value-noise cells per mm along the boundary, two octaves; artistic.
    static let raggedCellsPerMillimetre = 0.12
    /// Mild variation along a seam: value-noise cells per mm; artistic.
    static let seamCellsPerMillimetre = 0.12

    /// How the light reaches the layers: from behind the base (red first), from the front, or piped along the base.
    enum Side: Double, CaseIterable {
        case back = 0
        case front = 1
        case piped = 2
    }

    /// Where a cause's light comes from.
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
        /// Depth of the lit region from the entering edge, mm (a band's width for `acrossFilm`).
        let depth: ClosedRange<Double>
        /// Fall from the source toward the boundary, stops over the whole depth.
        var fallStops: ClosedRange<Double> = 0...0
        var strength: ClosedRange<Double>
        /// Window along the entering edge (half width, mm) and how it widens per mm inward; nil: the whole edge.
        var alongHalfWidth: ClosedRange<Double>? = nil
        var fan: ClosedRange<Double> = 0...0
        var ragged: ClosedRange<Double> = 0...0
        /// Repeat along the film from a wound roll's circumference, π·d for a roll diameter d in mm; nil: none.
        var rollDiameter: ClosedRange<Double>? = nil
        var seamVariation = 0.0
        /// Strength falls by this many stops from the start to the end of the roll (wraps deeper in a wound roll).
        var rollDepthStops = 0.0
    }

    /// The causes, artistic geometry except the measured penumbras, band widths and fog raggedness (docs/ENGINE.md).
    static let causes: [Cause] = [
        Cause(
            name: "gate seal", weight: 0.25, side: .back, entry: .longEdge, penumbra: 0.8...2.3, depth: 3...7, fallStops: 6...9,
            strength: 0.25...0.7, alongHalfWidth: 2...6, fan: 0.2...0.6, seamVariation: 0.3),
        Cause(
            name: "back not closed", weight: 0.12, side: .back, entry: .longEdge, penumbra: 2...4, depth: 20...36, fallStops: 3...5,
            strength: 0.2...0.5, seamVariation: 0.3),
        Cause(
            name: "wound roll", weight: 0.25, side: .back, entry: .acrossFilm, penumbra: 0.8...2.3, depth: 3...8, strength: 0.15...0.5,
            rollDiameter: 11...22, rollDepthStops: 3),
        Cause(
            name: "loading band", weight: 1.2, rollEnds: 0.08, side: .back, entry: .acrossFilm, penumbra: 1.3...2.3, depth: 8...12.5,
            strength: 0.12...0.4),
        Cause(
            name: "loading fog", weight: 0.8, rollEnds: 0.08, side: .back, entry: .end, penumbra: 0.9...1.2, depth: 7.2...18,
            fallStops: 1.5...2.5,
            strength: 0.9...1.3, ragged: 5...7),
        Cause(
            name: "base piping", weight: 0.2, side: .piped, entry: .longEdge, penumbra: 0.01...0.02, depth: 0.1...0.3,
            strength: 0.002...0.01),
        Cause(
            name: "front pinhole", weight: 0.05, side: .front, entry: .longEdge, penumbra: 4...8, depth: 20...36, fallStops: 2...4,
            strength: 0.01...0.04),
    ]
    /// A thin piping rim joins other causes this often; artistic.
    static let pipingRimChance = 0.35
    /// The loading cause adds a second band this often (the owner's start-of-roll frame has two); artistic.
    static let secondBandChance = 0.5

    /// One evaluated cause: `rows` are the kernel's four float4s (docs/ENGINE.md, "Light leak").
    struct Record: Equatable {
        /// The cause it was drawn from (not a kernel argument).
        var cause = ""
        /// Unit normal toward the light (frame mm, along an axis), boundary offset `c` (d = n·p − c, lit where d > 0) and
        /// penumbra; the along-boundary coordinate is p·(|n.y|, |n.x|).
        var normal = SIMD2<Double>(0, 1), offset = 0.0, penumbra = minimumPenumbraMillimetres
        /// Band width (0: none), fall rate (stops per mm toward the boundary), the source's d, strength.
        var width = 0.0, fallPerMillimetre = 0.0, source = 0.0, strength = 0.0
        /// Window along the boundary: centre and half width (0: none) in mm, widening per mm from the source.
        var alongCentre = 0.0, alongHalfWidth = 0.0, fan = 0.0
        /// Ragged amplitude (mm), repeat period (mm, 0: none), seam variation, side, noise lane.
        var ragged = 0.0, period = 0.0, seamVariation = 0.0, side = Side.back, lane = 0

        var rows: [SIMD4<Double>] {
            [
                SIMD4(normal.x, normal.y, offset, penumbra), SIMD4(width, fallPerMillimetre, source, strength),
                SIMD4(alongCentre, alongHalfWidth, fan, ragged), SIMD4(period, seamVariation, side.rawValue, Double(lane)),
            ]
        }
    }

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
            r.fallPerMillimetre = pick(cause.fallStops) / depth
            if let half = cause.alongHalfWidth {
                r.alongHalfWidth = pick(half)
                r.alongCentre = pick(0.15...0.85) * (alongFilm ? frame.y : frame.x)
                r.fan = pick(cause.fan)
            }
        case .acrossFilm:
            // A band across the film from x = offset, `depth` wide; a wound roll repeats it every π·d.
            r.normal = SIMD2(1, 0)
            r.width = depth
            r.period = cause.rollDiameter.map { Double.pi * pick($0) } ?? 0
            // One band starts inside the frame; a wound roll's repeats follow every period.
            r.offset = pick(0...1) * (frame.x - depth)
            r.source = depth
        }
        return r
    }

    /// The leak's shares of the peak at frame point `p` (mm), per side (back, front, piped) (kernel `lightLeak`).
    static func field(at p: SIMD2<Double>, records: [Record], variation: Int) -> SIMD3<Double> {
        var f = SIMD3<Double>.zero
        for r in records {
            let along = dot(p, SIMD2(abs(r.normal.y), abs(r.normal.x)))
            var d = dot(p, r.normal) - r.offset
            if r.ragged > 0 {
                let lane = UInt32(2 * r.lane)
                let n =
                    valueNoise(along * raggedCellsPerMillimetre, lane: lane, variation: variation) * (2.0 / 3)
                    + valueNoise(along * raggedCellsPerMillimetre * 3, lane: lane + 1, variation: variation) / 3
                d += r.ragged * 2 * (n - 0.5)
            }
            // Wrapped opposite the band's middle, so both penumbras stay whole.
            if r.period > 0 { d -= r.period * ((d - r.width / 2) / r.period + 0.5).rounded(.down) }
            var e = smoothstep(-r.penumbra / 2, r.penumbra / 2, d)
            if r.width > 0 { e *= 1 - smoothstep(r.width - r.penumbra / 2, r.width + r.penumbra / 2, d) }
            e *= exp2(-r.fallPerMillimetre * max(r.source - d, 0))
            if r.alongHalfWidth > 0 {
                let half = r.alongHalfWidth + r.fan * max(r.source - d, 0)
                e *= 1 - smoothstep(half - r.penumbra, half + r.penumbra, abs(along - r.alongCentre))
            }
            if r.seamVariation > 0 {
                e *= 1 - r.seamVariation * valueNoise(along * seamCellsPerMillimetre, lane: seamLane + UInt32(r.lane), variation: variation)
            }
            f[Int(r.side.rawValue)] += r.strength * e
        }
        return f
    }

    /// Red-layer exposure of the peak at `amount`: 0.18·(2^(peakStops·amount) − 1), so 0 is no leak.
    static func peakExposure(amount: Double) -> Double { 0.18 * (pow(2, peakStops * amount) - 1) }

    /// Linear P3 light of a side's peak at `amount`, through `model`'s inverse sensitivity so the layers see its shares.
    static func light(_ side: Side, for model: FilmModel, amount: Double) -> SIMD3<Double> {
        let shares: SIMD3<Double>
        switch side {
        case .back: shares = backLayerShares
        case .front: shares = frontLayerShares
        case .piped: shares = pipedLayerShares
        }
        return model.inverseSensitivity * (shares * peakExposure(amount: amount))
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

    /// Lanes: ragged boundaries use 2·record and 2·record + 1, seams `seamLane` + record, the draws `parameterLane`.
    static let seamLane: UInt32 = 16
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

    /// The kernel's arguments after the scene: frame, the back, front and piped lights (piped w: the variation), then
    /// four rows per record.
    static func kernelArguments(extent: CGRect, model: FilmModel, amount: Double, variation: Int) -> [CIVector] {
        let aspect = min(extent.width, extent.height) / max(extent.width, extent.height)
        let records = records(variation: variation, aspect: aspect)
        let padded = records + Array(repeating: Record(), count: maximumRecords - records.count)
        return [
            CIVector(cgRect: extent), CIVector(light(.back, for: model, amount: amount), w: 0),
            CIVector(light(.front, for: model, amount: amount), w: 0),
            CIVector(light(.piped, for: model, amount: amount), w: Double(variation)),
        ] + padded.flatMap(\.rows).map { CIVector($0) }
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

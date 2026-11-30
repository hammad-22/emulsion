import simd

/// The leak's causes as data, and how a variation draws records from them: every parameter is continuous, so a
/// variation indexes a large space of leaks, not a list of presets (docs/ENGINE.md, "Light leak").
extension LightLeak {
    /// Where a cause's light comes from: an edge of the frame, a band across the film, or a round spot.
    enum Entry { case longEdge, end, acrossFilm, spot }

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
        /// How much that width varies along the seam (share, ±).
        var penumbraVariation: ClosedRange<Double> = 0...0
        /// Depth of the lit region from the entering edge, mm, a band's width or a spot's diameter, drawn as
        /// lower + span·u^depthSkew for a uniform u (a skew over 1 favours shallow draws).
        let depth: ClosedRange<Double>
        var depthSkew = 1.0
        /// A band's far edge penumbra as a share of its width (its soft tail); 0: no far edge.
        var tailShare: ClosedRange<Double> = 0...0
        /// Fall over the whole depth, stops: from the source edge (edge causes) or from the hard edge (bands).
        var fallStops: ClosedRange<Double> = 0...0
        var strength: ClosedRange<Double>
        /// Tilt from square to the frame, degrees (a door seal or a curled leader is a little off).
        var angle: ClosedRange<Double> = 0...0
        /// Window along the boundary (half width, mm) and how it widens per mm from the source; nil: the whole edge.
        var alongHalfWidth: ClosedRange<Double>? = nil
        var fan: ClosedRange<Double> = 0...0
        /// Chance the leak stops partway along (a window over part of the frame) and how much of it it covers (share).
        var partialChance = 0.0
        var partialShare: ClosedRange<Double> = 0.3...0.8
        /// Fall along the seam, stops per mm, from a random point toward a random end.
        var alongFall: ClosedRange<Double> = 0...0
        /// Ragged boundary amplitude, mm, and the scale of its wavelengths (×).
        var ragged: ClosedRange<Double> = 0...0
        var raggedScale: ClosedRange<Double> = 1...1
        /// Repeat along the film from a wound roll's circumference, π·d for a roll diameter d in mm; nil: none.
        var rollDiameter: ClosedRange<Double>? = nil
        var seamVariation: ClosedRange<Double> = 0...0
        /// Strength falls by this many stops from the start to the end of the roll (wraps deeper in a wound roll).
        var rollDepthStops = 0.0
        /// Highest layer exposure the cause reaches, stops over mid-gray (soft limit), so it stays see-through; nil: none.
        /// Bands: 2–3.2, the owner's strongest bands (orange, L* 42–53, the picture visible) on the calibration curve.
        var ceilingStops: ClosedRange<Double>? = nil
        /// The ceiling follows the depth instead of its own draw: lower + span·share³, share the depth's place in its
        /// range, so only the deepest reach the top (a fog is see-through orange unless it is deep; artistic).
        var ceilingFollowsDepth = false
        /// Chance the light reaches only toward one corner of its entering edge, and how far along that edge (share).
        var cornerChance = 0.0
        var cornerShare: ClosedRange<Double> = 0.35...0.7
        /// Chance the cause adds a second band of its own, kept only beside the first (the owner's start-of-roll frame
        /// has two); artistic.
        var secondBandChance = 0.0
        /// Deeper than this (mm), the cause stands alone: no other cause joins it (nil: any depth).
        var standsAloneBeyondDepth: Double? = nil
        /// Whether the cause can join another as an extra; the piping rim joins on its own (`pipingRimChance`).
        var joinsAsExtra = true
        /// Chance the light also enters by the opposite edge, with its own draws (a back open on both sides).
        var bothEdgesChance = 0.0
    }

    /// The causes, artistic geometry except the measured penumbras, band widths and fog roughness (docs/ENGINE.md).
    static let causes: [Cause] = [
        Cause(
            name: "gate seal", weight: 0.25, side: .back, entry: .longEdge, penumbra: 0.8...2.3, penumbraVariation: 0...0.6, depth: 2...4,
            fallStops: 6...9, strength: 0.3...0.8, angle: -4...4, alongHalfWidth: 2...6, fan: 0.2...0.6, alongFall: 0...0.25,
            seamVariation: 0.1...0.5, ceilingStops: 3.5...5),
        Cause(
            name: "back not closed", weight: 0.12, side: .back, entry: .longEdge, penumbra: 2...4, penumbraVariation: 0...0.5, depth: 5...9,
            fallStops: 7...9, strength: 0.3...0.6, angle: -5...5, partialChance: 0.4, alongFall: 0...0.15, seamVariation: 0.1...0.5,
            ceilingStops: 3.5...5, bothEdgesChance: 0.35),
        Cause(
            name: "wound roll", weight: 0.25, side: .back, entry: .acrossFilm, penumbra: 0.8...2.3, penumbraVariation: 0...0.6,
            depth: 4...9,
            tailShare: 0.3...0.8, fallStops: 2...4, strength: 0.12...0.35, angle: -5...5, partialChance: 0.35, alongFall: 0...0.1,
            rollDiameter: 11...22, seamVariation: 0...0.4, rollDepthStops: 3, ceilingStops: 2...3.2),
        Cause(
            name: "loading band", weight: 1.2, rollEnds: 0.08, side: .back, entry: .acrossFilm, penumbra: 1.3...2.3,
            penumbraVariation: 0...0.6, depth: 12...16, tailShare: 0.3...0.8, fallStops: 3...5, strength: 0.15...0.35, angle: -5...5,
            partialChance: 0.3, alongFall: 0...0.1, seamVariation: 0...0.4, ceilingStops: 1.8...2.7, secondBandChance: 0.5),
        Cause(
            name: "loading fog", weight: 0.25, rollEnds: 0.08, side: .back, entry: .end, penumbra: 0.9...1.2, penumbraVariation: 0...0.4,
            depth: 2.5...18, depthSkew: 1.5, fallStops: 2.5...4, strength: 0.9...1.3, angle: -6...6, alongFall: 0...0.05, ragged: 3...5,
            raggedScale: 0.7...1.4, ceilingStops: 2.2...9,
            ceilingFollowsDepth: true, cornerChance: 0.3, standsAloneBeyondDepth: 9),
        pipingRim,
        Cause(
            name: "front pinhole", weight: 0.05, side: .front, entry: .spot, penumbra: 0.3...0.5, depth: 1.5...4, tailShare: 0.6...1,
            strength: 0.02...0.06),
    ]
    /// Base piping: a cause of its own, and a thin rim that joins other causes `pipingRimChance` of the time; artistic.
    static let pipingRim = Cause(
        name: "base piping", weight: 0.2, side: .piped, entry: .longEdge, penumbra: 0.01...0.02, depth: 0.1...0.3, strength: 0.01...0.04,
        partialChance: 0.5, alongFall: 0...0.15, joinsAsExtra: false)
    static let pipingRimChance = 0.35
    /// Other causes join the first this often (a second, and of those a third this often); each is a different cause
    /// with its own draws, never piping (the rim covers it). Artistic: a camera can leak in more than one place, and a
    /// frame at the end of a roll can be both fogged and banded.
    static let extraCauseChance = 0.35
    static let thirdCauseChance = 0.3
    /// An extra cause's strength (second, third): separate accidents rarely all hit hard, so each extra is weaker, and
    /// a frame with three causes stays mostly picture. Artistic, set so no multi-cause draw lights more than about a
    /// third of the frame at amount 0.6 (`LightLeakTests.combinedCausesLeaveMostOfThePicture`).
    static let extraCauseStrength = [0.5, 0.35]
    /// The main cause's strength when three causes meet, for the same reason.
    static let threeCauseMainStrength = 0.7
    /// An extra cause's highest exposure: 1.5 stops over mid-gray, where the back-side light is still red (green under
    /// a tenth of red), so an extra edge glow stays a red glow at amount 1 instead of an orange or yellow wash over the
    /// main cause. Artistic.
    static let extraCauseCeilingExposure = midGrayExposure * pow(2, 1.5)

    /// One evaluated cause: `rows` are the kernel's six float4s (docs/ENGINE.md, "Light leak").
    struct Record: Equatable {
        /// The cause it was drawn from, its drawn depth or width (mm) and, for a band, where it starts along the film
        /// before its tilt (mm): not kernel arguments, and free of the frame's aspect, so a preview and its export
        /// (whose rounded sizes differ slightly in aspect) make the same choices from them.
        var cause = "", depth = 0.0, start = 0.0
        /// Unit normal (frame mm), boundary offset `c` (d = n·p − c, lit where d > 0) and the hard edge's penumbra; the
        /// along-boundary coordinate is p·t, t the normal turned a quarter toward +x+y (`tangent`).
        var normal = SIMD2<Double>(0, 1), offset = 0.0, penumbra = minimumPenumbraMillimetres
        /// Band width (0: none), fall (stops per mm away from `source`), the brightest d, strength.
        var width = 0.0, fallPerMillimetre = 0.0, source = 0.0, strength = 0.0
        /// Window along the boundary: centre and half width (0: none) in mm, widening per mm from the source.
        var alongCentre = 0.0, alongHalfWidth = 0.0, fan = 0.0
        /// Ragged amplitude (mm), repeat period (mm, 0: none), seam variation, side, noise lane.
        var ragged = 0.0, period = 0.0, seamVariation = 0.0, side = Side.back, lane = 0
        /// The far edge's penumbra, how much the hard edge's penumbra varies along the seam, and the fall along the
        /// seam (stops per mm, signed: toward +along when positive) from `alongStart`.
        var tailPenumbra = 0.0, penumbraVariation = 0.0, alongFall = 0.0, alongStart = 0.0
        /// Soft limit on the record's layer exposure (linear, 0: none), the scale of its ragged wavelengths, the
        /// softness of the window's ends (mm) and whether it is a round spot: diameter `width`, centred `width`/2 in
        /// from `offset` and at `alongCentre`, its edge `tailPenumbra` soft.
        var ceilingExposure = 0.0, raggedScale = 1.0, alongSoftness = 0.0, spot = false

        var rows: [SIMD4<Double>] {
            [
                SIMD4(normal.x, normal.y, offset, penumbra), SIMD4(width, fallPerMillimetre, source, strength),
                SIMD4(alongCentre, alongHalfWidth, fan, ragged), SIMD4(period, seamVariation, side.rawValue, Double(lane)),
                SIMD4(tailPenumbra, penumbraVariation, alongFall, alongStart),
                SIMD4(ceilingExposure, raggedScale, alongSoftness, spot ? 1 : 0),
            ]
        }
    }

    /// The along-boundary direction for `normal`: turned a quarter toward +x+y, so it increases with x or y.
    static func tangent(_ normal: SIMD2<Double>) -> SIMD2<Double> {
        let t = SIMD2(-normal.y, normal.x)
        return t.x + t.y < 0 ? -t : t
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
        let candidates = causes.filter { cause in cause.rollEnds.map { roll < $0 || roll > 1 - $0 } ?? true }
        func choose(from candidates: [Cause]) -> Cause {
            var choice = draw() * candidates.map(\.weight).reduce(0, +)
            return candidates.first {
                choice -= $0.weight
                return choice < 0
            } ?? candidates[candidates.count - 1]
        }
        let frame = SIMD2(FilmLook.frameWidthMillimetres, FilmLook.frameWidthMillimetres * aspect)
        func add(_ cause: Cause, to records: inout [Record]) {
            records.append(record(cause, frame: frame, roll: roll, lane: records.count, pick: pick, draw: draw))
        }
        let cause = choose(from: candidates)
        var records: [Record] = []
        add(cause, to: &records)
        if cause.secondBandChance > 0, draw() < cause.secondBandChance {
            // Only beside the first: overlapping bands would add past their see-through ceiling.
            let second = record(cause, frame: frame, roll: roll, lane: records.count, pick: pick, draw: draw)
            if !overlap(second, records[0]) { records.append(second) }
        }
        if draw() < cause.bothEdgesChance {
            records.append(record(cause, frame: frame, roll: roll, lane: records.count, pick: pick, draw: draw, opposite: records[0]))
        }
        // Different causes only: a second fog would enter from the other end, which one end of a roll cannot do.
        var extras = draw() < extraCauseChance ? (draw() < thirdCauseChance ? 2 : 1) : 0
        // A fog this deep already fogs about a quarter of the frame or more: a frame that lay that exposed at the end of
        // the roll reads as one fogged end, not a sum of accidents (artistic).
        if let depth = cause.standsAloneBeyondDepth, records[0].depth > depth { extras = 0 }
        if extras == 2 { for i in records.indices { records[i].strength *= threeCauseMainStrength } }
        for extra in 0..<extras {
            let present = Set(records.map(\.cause))
            let others = candidates.filter { !present.contains($0.name) && $0.joinsAsExtra }
            var joined = record(choose(from: others), frame: frame, roll: roll, lane: records.count, pick: pick, draw: draw)
            joined.strength *= extraCauseStrength[extra]
            joined.ceilingExposure = min(joined.ceilingExposure, extraCauseCeilingExposure)
            records.append(joined)
        }
        // The rim joins every other cause (piping itself is the rim).
        if cause.joinsAsExtra, draw() < pipingRimChance { add(pipingRim, to: &records) }
        return Array(records.prefix(maximumRecords))
    }

    /// Whether two bands across the film share any of their width, along the film before their tilt.
    private static func overlap(_ a: Record, _ b: Record) -> Bool {
        abs((a.start + a.width / 2) - (b.start + b.width / 2)) < (a.width + b.width) / 2
    }

    /// `cause` drawn into a record on a frame `frame` mm (long, short); an edge cause enters opposite `opposite` if given.
    private static func record(
        _ cause: Cause, frame: SIMD2<Double>, roll: Double, lane: Int, pick: (ClosedRange<Double>) -> Double, draw: () -> Double,
        opposite: Record? = nil
    ) -> Record {
        var r = Record()
        r.cause = cause.name
        r.penumbra = max(pick(cause.penumbra) * penumbraPerVisibleMillimetre, minimumPenumbraMillimetres)
        r.penumbraVariation = pick(cause.penumbraVariation)
        r.strength = pick(cause.strength) * pow(2, -cause.rollDepthStops * roll)
        r.side = cause.side
        r.lane = lane
        r.seamVariation = pick(cause.seamVariation)
        let ragged = pick(cause.ragged)
        r.raggedScale = pick(cause.raggedScale)
        let drawnCeiling = cause.ceilingFollowsDepth ? nil : cause.ceilingStops.map(pick)
        let depthShare = pow(draw(), cause.depthSkew)
        let depth = cause.depth.lowerBound + (cause.depth.upperBound - cause.depth.lowerBound) * depthShare
        r.depth = depth
        let ceilingStops = drawnCeiling ?? cause.ceilingStops.map { $0.lowerBound + ($0.upperBound - $0.lowerBound) * pow(depthShare, 3) }
        r.ceilingExposure = ceilingStops.map { midGrayExposure * pow(2, $0) } ?? 0
        // At most half the depth, so a shallow boundary never reaches the entering edge and the body stays whole.
        r.ragged = min(ragged, depth / 2)
        r.fallPerMillimetre = pick(cause.fallStops) / depth
        let tilt = pick(cause.angle) * .pi / 180
        func turned(_ v: SIMD2<Double>) -> SIMD2<Double> { SIMD2(v.x * cos(tilt) - v.y * sin(tilt), v.x * sin(tilt) + v.y * cos(tilt)) }
        let centre = frame / 2
        var alongLength: Double
        switch cause.entry {
        case .longEdge, .end:
            // Inward normal m from the entering edge; the light comes from the edge: n = −m turned by the tilt, and the
            // boundary sits `depth` in at the edge's middle, so d = depth at the edge there.
            let alongFilm = cause.entry == .end
            // The far edge's light points toward +x+y (n = −m), so the opposite of a far record is near.
            let far = opposite.map { $0.normal.x + $0.normal.y < 0 } ?? (draw() < 0.5)
            let m = alongFilm ? SIMD2<Double>(far ? -1 : 1, 0) : SIMD2<Double>(0, far ? -1 : 1)
            let edgeMiddle = alongFilm ? SIMD2(far ? frame.x : 0, centre.y) : SIMD2(centre.x, far ? frame.y : 0)
            r.normal = turned(-m)
            r.offset = dot(r.normal, edgeMiddle) - depth
            r.source = depth
            alongLength = alongFilm ? frame.y : frame.x
            if let half = cause.alongHalfWidth {
                r.alongHalfWidth = pick(half)
                r.alongCentre = dot(tangent(r.normal), edgeMiddle) + (pick(0.15...0.85) - 0.5) * alongLength
                r.fan = pick(cause.fan)
            }
            if cause.cornerChance > 0, draw() < cause.cornerChance {
                // Toward one corner: the same front from the entering edge, `depth` deep along the long edge at the
                // corner and tapering to nothing `share` of the way along the entering edge, a straight (ragged) front
                // across the corner, brightest at the corner.
                let entering = edgeMiddle.x
                let corner = SIMD2(entering, draw() < 0.5 ? 0 : frame.y)
                let along = pick(cause.cornerShare) * frame.y * (corner.y == 0 ? 1 : -1)
                let deep = SIMD2(entering + m.x * depth, corner.y)
                let front = SIMD2(entering, corner.y + along) - deep
                var normal = simd_normalize(SIMD2(-front.y, front.x))
                if dot(normal, corner - deep) < 0 { normal = -normal }
                r.normal = normal
                r.offset = dot(normal, deep)
                r.source = dot(normal, corner) - r.offset
                r.fallPerMillimetre *= depth / r.source
                r.ragged = min(r.ragged, r.source / 2)
            }
        case .acrossFilm:
            // A band across the film from x = offset, brightest at its hard edge and fading across its width; a wound
            // roll repeats it every π·d. One band starts inside the frame.
            r.normal = turned(SIMD2(1, 0))
            r.width = depth
            r.tailPenumbra = max(pick(cause.tailShare) * depth, r.penumbra)
            r.period = cause.rollDiameter.map { Double.pi * pick($0) } ?? 0
            r.start = pick(0...1) * (frame.x - depth)
            r.offset = dot(r.normal, SIMD2(r.start, centre.y))
            r.source = 0
            alongLength = frame.y
        case .spot:
            // A round spot anywhere on the frame, soft over `tailPenumbra`.
            r.normal = SIMD2(1, 0)
            r.width = depth
            r.tailPenumbra = pick(cause.tailShare) * depth
            r.offset = pick(0...1) * (frame.x - depth)
            r.alongCentre = dot(tangent(r.normal), SIMD2(centre.x, pick(0.1...0.9) * frame.y))
            r.spot = true
            alongLength = frame.y
        }
        r.alongSoftness = max(r.penumbra, r.tailPenumbra)
        let alongMiddle = dot(tangent(r.normal), centre)
        if r.alongHalfWidth == 0, draw() < cause.partialChance {
            // A partial leak: covers part of the frame along the seam from one end, its end soft.
            let share = pick(cause.partialShare)
            let fromLow = draw() < 0.5
            r.alongHalfWidth = share * alongLength / 2
            r.alongCentre = alongMiddle + (fromLow ? -1 : 1) * (alongLength - share * alongLength) / 2
            r.alongSoftness = max(r.alongSoftness, pick(2...6))
        }
        let fall = pick(cause.alongFall)
        r.alongFall = draw() < 0.5 ? fall : -fall
        r.alongStart = alongMiddle + (pick(0...1) - 0.5) * alongLength
        return r
    }
}

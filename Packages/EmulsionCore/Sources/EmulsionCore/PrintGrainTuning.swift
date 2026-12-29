import Foundation

/// Lab tuning of the looks' grain (`Kernels.printGrain`, MOV-179; for the lab build, and black-and-white film's grain without color): artistic. The defaults are the
/// approved grain, the owner's pick of 15 Nov 2026 (docs/DECISIONS.md), and render it bit for bit.
public struct PrintGrainTuning: Codable, Hashable, Sendable {
    /// Speck size, × the approved cell (`FilmLook.printGrainCell`).
    public var cellScale = 1.0
    /// Weight of the second, finer octave (cells 2.03× smaller) against the first.
    public var fineOctaveWeight = Self.approvedFineOctaveWeight
    /// Size mix: the weight of the coarse octave.
    public var coarseWeight = Self.approvedCoarseWeight
    /// How many times wider the coarse octave's cells are than the first octave's.
    public var coarseScale = Self.approvedCoarseScale
    /// The amount above which only the fine octaves grow (1: no knee, the coarse octave grows to the top).
    public var coarseKnee = Self.approvedCoarseKnee
    /// Uneven speck strength: the floor and spread of the per-pixel gain `speckBase + speckSpread·h²`, h uniform 0…1.
    public var speckBase = Self.approvedSpeckBase
    public var speckSpread = Self.approvedSpeckSpread
    /// Lightness grain per unit amount, on cube-root lightness.
    public var strength = Self.approvedStrength
    /// Tone envelope: the cube-root lightness by which grain has fully risen out of black, and how far it falls
    /// across the highlights (of the envelope's 1.1 peak).
    public var toneShadowRise = Self.approvedToneShadowRise
    public var toneHighlightFall = Self.approvedToneHighlightFall
    /// −1 more grain in the darks … +1 more in the brights.
    public var toneBalance = 0.0
    /// Share of the grain that differs between the layers.
    public var colorHint = Self.approvedColorHint
    /// Added to the photo's seed, wrapping below `Adjustments.grainSeedCount`; the photo's stored seed is untouched.
    public var seedOffset = 0

    public init() {}

    public static let cellScaleRange = 0.5...3.0
    public static let fineOctaveWeightRange = 0.0...1.0
    public static let coarseWeightRange = 0.0...1.5
    public static let coarseScaleRange = 1.2...4.0
    public static let coarseKneeRange = 0.0...1.0
    public static let speckBaseRange = 0.0...1.0
    public static let speckSpreadRange = 0.0...1.8
    public static let strengthRange = 0.0...0.15
    /// Above the envelope's fixed start (lightness 0.03), so the rise never collapses to a step.
    public static let toneShadowRiseRange = 0.05...0.5
    /// Up to the envelope's 1.1 peak: at 1.1 the grain is gone by lightness 0.92.
    public static let toneHighlightFallRange = 0.0...1.1
    public static let toneBalanceRange = -1.0...1.0
    public static let colorHintRange = 0.0...0.5
    public static let seedOffsetRange = 0...(Adjustments.grainSeedCount - 1)

    public func clamped() -> PrintGrainTuning {
        var t = self
        t.cellScale = cellScale.clamped(to: Self.cellScaleRange)
        t.fineOctaveWeight = fineOctaveWeight.clamped(to: Self.fineOctaveWeightRange)
        t.coarseWeight = coarseWeight.clamped(to: Self.coarseWeightRange)
        t.coarseScale = coarseScale.clamped(to: Self.coarseScaleRange)
        t.coarseKnee = coarseKnee.clamped(to: Self.coarseKneeRange)
        t.speckBase = speckBase.clamped(to: Self.speckBaseRange)
        t.speckSpread = speckSpread.clamped(to: Self.speckSpreadRange)
        t.strength = strength.clamped(to: Self.strengthRange)
        t.toneShadowRise = toneShadowRise.clamped(to: Self.toneShadowRiseRange)
        t.toneHighlightFall = toneHighlightFall.clamped(to: Self.toneHighlightFallRange)
        t.toneBalance = toneBalance.clamped(to: Self.toneBalanceRange)
        t.colorHint = colorHint.clamped(to: Self.colorHintRange)
        t.seedOffset = seedOffset.clamped(to: Self.seedOffsetRange)
        return t
    }
}

extension PrintGrainTuning {
    static let approved = PrintGrainTuning()
    // The approved shape: copies of Emulsion.ci.metal's `.5` octave weight, printGrainCoarseScale (its reciprocal),
    // printGrainCoarseWeight, printGrainCoarseNorm, printGrainCoarseKnee, printGrainSpeckBase, printGrainSpeckSpread,
    // printGrainSpeckNorm, printGrainStrength, printGrainTone's .25 and .6, and printGrainColorHint (reasons there).
    static let approvedFineOctaveWeight = 0.5
    static let approvedCoarseScale = 1.7
    static let approvedCoarseWeight = 0.7
    static let approvedCoarseNorm = 0.847
    static let approvedCoarseKnee = 0.45
    static let approvedSpeckBase = 0.55
    static let approvedSpeckSpread = 0.9
    static let approvedSpeckNorm = 1.122
    static let approvedStrength = 0.045
    static let approvedToneShadowRise = 0.25
    static let approvedToneHighlightFall = 0.6
    static let approvedColorHint = 0.12

    /// The octaves' normalization: for octaves of equal variance the noise's variance goes as 1 + fine² + coarse², so
    /// the approved norm scales by √(variance at approved / variance at these weights); exactly the approved norm at the
    /// approved weights, approximate elsewhere, and blind to the knee (docs/ENGINE.md, "Lab tuning").
    static func coarseNorm(weight: Double, fineWeight: Double = approvedFineOctaveWeight) -> Double {
        func variance(_ fine: Double, _ coarse: Double) -> Double { 1 + fine * fine + coarse * coarse }
        return approvedCoarseNorm
            * (variance(approvedFineOctaveWeight, approvedCoarseWeight) / variance(fineWeight, weight)).squareRoot()
    }

    /// The speck gain's normalization: the mean square of b + s·h² for h uniform on 0…1 is b² + 2bs/3 + s²/5; exactly
    /// the approved norm at the approved base and spread. Infinite with no specks at all (b = s = 0), so floored there.
    static func speckNorm(spread: Double, base: Double = approvedSpeckBase) -> Double {
        func meanSquare(_ b: Double, _ s: Double) -> Double { b * b + 2 * b * s / 3 + s * s / 5 }
        let moved = max(meanSquare(base, spread), minimumSpeckMeanSquare)
        return approvedSpeckNorm * (meanSquare(approvedSpeckBase, approvedSpeckSpread) / moved).squareRoot()
    }

    /// Keeps the speck norm finite when base and spread are both 0 (the grain is then gone either way).
    private static let minimumSpeckMeanSquare = 1e-6

    /// The grain's seed for a photo seeded `photoSeed`: unchanged with no offset, else wrapped below `Adjustments.grainSeedCount`.
    func seed(for photoSeed: Double) -> Double {
        guard seedOffset != 0 else { return photoSeed }
        return (photoSeed + Double(seedOffset)).truncatingRemainder(dividingBy: Double(Adjustments.grainSeedCount))
    }
}

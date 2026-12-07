import Foundation

/// Lab tuning of halation (MOV-179). The defaults are the engine's own values and render the approved halation bit for
/// bit; any other value takes the tuned glow and film-kernel arguments (`Halation+Tuning`). The start and full shares
/// are not rendered yet: they set the clipped light, measured once per photo outside the render.
public struct HalationTuning: Codable, Hashable, Sendable {
    /// The light the base returns, stops over the stock's.
    public var returnGainStops = 0.0
    /// Thickness of the film base, mm.
    public var baseThicknessMillimetres = Halation.baseThicknessMillimetres
    /// Forward-peaking exponent m of the light entering the base (profile R(θ)·cos^(4+m)θ).
    public var forwardExponent = Halation.forwardExponent
    /// Radius at which the kernel stops, mm on the film.
    public var supportRadiusMillimetres = Halation.supportRadiusMillimetres
    /// Width of the assumed frame, mm: one of `frameWidthsMillimetres`.
    public var frameWidthMillimetres = FilmLook.frameWidthMillimetres
    /// Share of the glow that reaches the green layer; nil: the stock's own.
    public var greenShare: Double? = nil
    /// Clipped-highlight estimate (artistic): stops a soft clip loses, and the most an extended clipped area gains.
    public var softClipStops = Halation.softClipStops
    public var extendedAreaStops = Halation.highlightEnergyExtendedStops
    /// Shares of the clip level where the estimate starts and where a pixel counts as fully clipped; start ≤ full.
    public var highlightStartShare = Halation.highlightEnergyStartShare
    public var highlightFullShare = Halation.highlightEnergyFullShare
    /// The surround brightness, relative to the clip, over which a lit surround takes the boost away; lower ≤ upper.
    public var litSurroundLower = Halation.litSurround.lowerBound
    public var litSurroundUpper = Halation.litSurround.upperBound
    /// The clip hardness min(c)/max(c) over which a soft clip's loss fades out; lower ≤ upper.
    public var hardClipLower = Halation.hardClipRange.lowerBound
    public var hardClipUpper = Halation.hardClipRange.upperBound

    public init() {}

    /// The engine's approved halation: the defaults.
    static let approved = HalationTuning()

    public static let returnGainStopsRange = -2.0...2.0
    public static let baseThicknessMillimetresRange = 0.08...0.20
    public static let forwardExponentRange = 1.0...8.0
    public static let supportRadiusMillimetresRange = 0.25...1.0
    /// The frame widths the lab offers, mm: Super 16, half frame, 35 mm and 6 × 6.
    public static let frameWidthsMillimetres = [12.5, 24, 36, 56]
    /// From the narrowest offered width to the widest.
    public static let frameWidthMillimetresRange: ClosedRange<Double> = {
        let widths = frameWidthsMillimetres
        guard let narrowest = widths.min(), let widest = widths.max() else {
            return FilmLook.frameWidthMillimetres...FilmLook.frameWidthMillimetres
        }
        return narrowest...widest
    }()
    public static let greenShareRange = 0.0...0.5
    public static let softClipStopsRange = 0.0...10.0
    public static let extendedAreaStopsRange = 0.0...10.0
    public static let highlightShareRange = 0.5...1.0
    /// Both are ratios to the clip level (surround) or of channels (hardness), so 0…1.
    public static let litSurroundRange = 0.0...1.0
    public static let hardClipRange = 0.0...1.0

    /// Every field in its range, and each lower edge at most its upper one (the upper edge moves up to it). Equal edges
    /// make a step, which the tuned evidence arguments keep `Halation.minimumEdgeSeparation` wide.
    public func clamped() -> HalationTuning {
        var t = self
        t.returnGainStops = returnGainStops.clamped(to: Self.returnGainStopsRange)
        t.baseThicknessMillimetres = baseThicknessMillimetres.clamped(to: Self.baseThicknessMillimetresRange)
        t.forwardExponent = forwardExponent.clamped(to: Self.forwardExponentRange)
        t.supportRadiusMillimetres = supportRadiusMillimetres.clamped(to: Self.supportRadiusMillimetresRange)
        t.frameWidthMillimetres = frameWidthMillimetres.clamped(to: Self.frameWidthMillimetresRange)
        t.greenShare = greenShare?.clamped(to: Self.greenShareRange)
        t.softClipStops = softClipStops.clamped(to: Self.softClipStopsRange)
        t.extendedAreaStops = extendedAreaStops.clamped(to: Self.extendedAreaStopsRange)
        (t.highlightStartShare, t.highlightFullShare) = Self.ordered(
            highlightStartShare, highlightFullShare, in: Self.highlightShareRange)
        (t.litSurroundLower, t.litSurroundUpper) = Self.ordered(litSurroundLower, litSurroundUpper, in: Self.litSurroundRange)
        (t.hardClipLower, t.hardClipUpper) = Self.ordered(hardClipLower, hardClipUpper, in: Self.hardClipRange)
        return t
    }

    private static func ordered(_ lower: Double, _ upper: Double, in range: ClosedRange<Double>) -> (Double, Double) {
        let lower = lower.clamped(to: range)
        return (lower, max(upper.clamped(to: range), lower))
    }
}

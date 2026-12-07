import EmulsionCore
import EmulsionKit
import Foundation

/// The lab's parameters by effect (MOV-179). Ranges and approved values come from EmulsionCore; adding a parameter is
/// one entry in a table below.
public enum LabControlGroup: String, CaseIterable, Identifiable, Sendable {
    case halation, grain, lightLeak

    public var id: Self { self }

    public var title: String {
        switch self {
        case .halation: "Halation"
        case .grain: "Grain"
        case .lightLeak: "Light leak"
        }
    }

    /// The group's controls for `edit`; none in the digicam process, which has no film to tune.
    public func controls(for edit: LabEdit) -> [LabControl] {
        edit.adjustments.process == .film ? allControls : []
    }

    /// Every control of the group, whatever the process; for readouts.
    var allControls: [LabControl] {
        switch self {
        case .halation: Self.halationControls
        case .grain: Self.grainControls
        case .lightLeak: Self.lightLeakControls
        }
    }

    private static let amountIncrement = 0.01

    // The tables below are built once. `nonisolated(unsafe)` is safe: they are `let`s of values whose only non-Sendable
    // part is a key path, which is immutable once built.

    nonisolated(unsafe) private static let halationControls: [LabControl] = [
        .init(
            id: "halation.amount", title: "Halation", note: "The editor's Halation amount. Artistic.", unit: .amount,
            keyPath: \.adjustments.halation, range: Adjustments.amountRange, increment: amountIncrement),
        halation(
            "halation.returnGain", "Return gain", "Light the base returns, over the stock's.", .stops, \.returnGainStops,
            HalationTuning.returnGainStopsRange, 0.1),
        halation(
            "halation.baseThickness", "Base thickness", "Film base thickness; sets the glow's radius.", .millimetres,
            \.baseThicknessMillimetres, HalationTuning.baseThicknessMillimetresRange, 0.001),
        halation(
            "halation.frameWidth", "Frame width", "Frame the glow assumes; the glow only. Experimental (real formats are MOV-31).",
            .millimetres,
            edit: \.frameWidthMillimetres, HalationTuning.frameWidthMillimetresRange, 0.5,
            allowedValues: HalationTuning.frameWidthsMillimetres),
        halation(
            "halation.greenShare", "Green share", "Share of the glow the green layer gets; rests at the stock's.", .percent,
            edit: \.greenShare, HalationTuning.greenShareRange, 0.005),
        .init(
            id: "halation.highlightEnergy", title: "Lamp energy", note: "Clipped-highlight estimate for the glow. Artistic.",
            unit: .stops, keyPath: \.adjustments.highlightEnergyStops, range: Adjustments.highlightEnergyRange, increment: 0.05),
        halation(
            "halation.forwardExponent", "Forward exponent", "How forward-peaked the light entering the base is.", .number,
            \.forwardExponent, HalationTuning.forwardExponentRange, 0.1),
        halation(
            "halation.supportRadius", "Support radius",
            "Where the glow's kernel is cut off; past 0.78 mm its grid coarsens (51 µm at 1 mm) to cap the cost.", .millimetres,
            \.supportRadiusMillimetres, HalationTuning.supportRadiusMillimetresRange, 0.01),
        halation(
            "halation.softClipStops", "Soft-clip loss", "Stops a source loses when not every channel clips. Artistic.", .stops,
            \.softClipStops, HalationTuning.softClipStopsRange, 0.1),
        halation(
            "halation.extendedAreaStops", "Extended-area boost", "Boost of a large clipped area, such as sky. Artistic.", .stops,
            \.extendedAreaStops, HalationTuning.extendedAreaStopsRange, 0.1),
        notYetRendered(
            "halation.highlightStartShare", "Clip start", "Share of the clip level where the estimate starts. Artistic.", .percent,
            \.highlightStartShare, HalationTuning.highlightShareRange, 0.01),
        notYetRendered(
            "halation.highlightFullShare", "Clip full", "Share of the clip level that counts as fully clipped.", .percent,
            \.highlightFullShare, HalationTuning.highlightShareRange, 0.01),
        halation(
            "halation.litSurroundLower", "Lit surround, from", "Surround brightness where the boost starts to fade. Artistic.",
            .percent, \.litSurroundLower, HalationTuning.litSurroundRange, 0.01),
        halation(
            "halation.litSurroundUpper", "Lit surround, to", "Surround brightness where the boost is gone. Artistic.", .percent,
            \.litSurroundUpper, HalationTuning.litSurroundRange, 0.01),
        halation(
            "halation.hardClipLower", "Hard clip, from", "Channel ratio below which a clip counts as soft. Artistic.", .percent,
            \.hardClipLower, HalationTuning.hardClipRange, 0.01),
        halation(
            "halation.hardClipUpper", "Hard clip, to", "Channel ratio above which a clip counts as hard. Artistic.", .percent,
            \.hardClipUpper, HalationTuning.hardClipRange, 0.01),
    ]

    /// A control of one `HalationTuning` field.
    private static func halation(
        _ id: String, _ title: String, _ note: String, _ unit: LabControl.Unit, _ field: WritableKeyPath<HalationTuning, Double>,
        _ range: ClosedRange<Double>, _ increment: Double
    ) -> LabControl {
        let tuning: WritableKeyPath<LabEdit, HalationTuning> = \.tuning.halation
        return halation(id, title, note, unit, edit: tuning.appending(path: field), range, increment)
    }

    /// A halation control on any edit key path.
    private static func halation(
        _ id: String, _ title: String, _ note: String, _ unit: LabControl.Unit, edit keyPath: WritableKeyPath<LabEdit, Double>,
        _ range: ClosedRange<Double>, _ increment: Double, allowedValues: [Double]? = nil
    ) -> LabControl {
        LabControl(
            id: id, title: title, note: note, unit: unit, keyPath: keyPath, range: range, increment: increment,
            allowedValues: allowedValues)
    }

    /// A control of a `HalationTuning` field the renderer doesn't read yet: the clip shares set the clipped light,
    /// measured once per photo outside the render (Packages/EmulsionKit/NOTES.md, "Lab").
    private static func notYetRendered(
        _ id: String, _ title: String, _ note: String, _ unit: LabControl.Unit, _ field: WritableKeyPath<HalationTuning, Double>,
        _ range: ClosedRange<Double>, _ increment: Double
    ) -> LabControl {
        halation(id, title, note + " Not yet rendered.", unit, field, range, increment)
    }

    nonisolated(unsafe) private static let grainControls: [LabControl] = [
        .init(
            id: "grain.amount", title: "Grain", note: "The editor's Grain amount. Artistic.", unit: .amount,
            keyPath: \.adjustments.grain, range: Adjustments.amountRange, increment: amountIncrement),
        grain(
            "grain.cellScale", "Speck size", "× the approved cell. Artistic.", .multiplier, \.cellScale,
            PrintGrainTuning.cellScaleRange, 0.05),
        grain(
            "grain.coarseWeight", "Coarse mix", "Weight of the coarse octave. Artistic.", .multiplier, \.coarseWeight,
            PrintGrainTuning.coarseWeightRange, 0.05),
        grain(
            "grain.toneBalance", "Tone balance", "More grain in the darks (−) or brights (+). Artistic.", .amount, \.toneBalance,
            PrintGrainTuning.toneBalanceRange, 0.01),
        grain(
            "grain.speckSpread", "Speck spread", "How uneven speck strength is. Artistic.", .number, \.speckSpread,
            PrintGrainTuning.speckSpreadRange, 0.05),
        grain(
            "grain.colorHint", "Color hint", "Share of the grain that differs between layers. Artistic.", .percent, \.colorHint,
            PrintGrainTuning.colorHintRange, 0.01),
        grain(
            "grain.fineOctaveWeight", "Fine mix", "Weight of the finer octave. Artistic.", .multiplier, \.fineOctaveWeight,
            PrintGrainTuning.fineOctaveWeightRange, 0.05),
        grain(
            "grain.coarseScale", "Coarse size", "How much wider the coarse octave's cells are. Artistic.", .multiplier,
            \.coarseScale, PrintGrainTuning.coarseScaleRange, 0.05),
        grain(
            "grain.coarseKnee", "Coarse knee", "Amount above which only the fine part grows; 100 is no knee. Artistic.", .amount,
            \.coarseKnee, PrintGrainTuning.coarseKneeRange, 0.01),
        grain(
            "grain.speckBase", "Speck floor", "Lowest per-pixel speck gain. Artistic.", .number, \.speckBase,
            PrintGrainTuning.speckBaseRange, 0.05),
        grain(
            "grain.strength", "Strength", "Lightness grain per unit amount, on cube-root lightness. Artistic.", .number,
            \.strength, PrintGrainTuning.strengthRange, 0.001),
        grain(
            "grain.toneShadowRise", "Shadow rise", "Lightness by which grain has fully risen out of black. Artistic.", .number,
            \.toneShadowRise, PrintGrainTuning.toneShadowRiseRange, 0.01),
        grain(
            "grain.toneHighlightFall", "Highlight fall", "How much the grain falls across the highlights. Artistic.", .number,
            \.toneHighlightFall, PrintGrainTuning.toneHighlightFallRange, 0.01),
    ]

    /// A control of one `PrintGrainTuning` field.
    private static func grain(
        _ id: String, _ title: String, _ note: String, _ unit: LabControl.Unit, _ field: WritableKeyPath<PrintGrainTuning, Double>,
        _ range: ClosedRange<Double>, _ increment: Double
    ) -> LabControl {
        let tuning: WritableKeyPath<LabEdit, PrintGrainTuning> = \.tuning.grain
        return LabControl(
            id: id, title: title, note: note, unit: unit, keyPath: tuning.appending(path: field), range: range, increment: increment)
    }

    nonisolated(unsafe) private static let lightLeakControls: [LabControl] = {
        let variations = Adjustments.lightLeakVariationRange
        return [
            .init(
                id: "lightLeak.amount", title: "Light leak", note: "The editor's Light Leak amount. Artistic.", unit: .amount,
                keyPath: \.adjustments.lightLeak, range: Adjustments.amountRange, increment: amountIncrement),
            .init(
                id: "lightLeak.variation", title: "Variation", note: "Which leak; the editor's Shuffle picks one at random. Artistic.",
                unit: .wholeNumber, keyPath: \.lightLeakVariation,
                range: Double(variations.lowerBound)...Double(variations.upperBound), increment: 1),
        ]
    }()
}

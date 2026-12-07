import Foundation

/// Experimental per-render tuning for the lab build (MOV-179). Never stored in `Adjustments`, `Recipe` or the library.
/// At `approved`, every render is bit-identical to one without it.
public struct LabTuning: Codable, Hashable, Sendable {
    public var halation = HalationTuning()
    public var grain = PrintGrainTuning()

    public init() {}

    /// The engine's approved look: the defaults.
    public static let approved = LabTuning()

    public var isApproved: Bool { self == .approved }

    public func clamped() -> LabTuning {
        var t = self
        t.halation = halation.clamped()
        t.grain = grain.clamped()
        return t
    }
}

extension LabTuning {
    /// The tuning a render of `adjustments` uses: approved for the digicam process, which ignores it, and when it already
    /// is once the fields no render reads (the halation clip shares) are at their approved values; else clamped, as the
    /// renderer applies it. Caches key on it, so the digicam process shares the main app's.
    public func effective(for adjustments: Adjustments) -> LabTuning {
        var rendered = self
        rendered.halation.highlightStartShare = HalationTuning.approved.highlightStartShare
        rendered.halation.highlightFullShare = HalationTuning.approved.highlightFullShare
        guard !rendered.isApproved, adjustments.process == .film else { return .approved }
        return rendered.clamped()
    }
}

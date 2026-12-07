import Foundation

/// A photo's measured highlight energy map and how it was measured (MOV-158).
public struct HighlightMeasurement: Sendable {
    public let map: HighlightEnergyMap
    public let report: HighlightMeasurementReport
}

/// What halation does with clipped light in the main frame that no dark frame has a counterpart for, even after the
/// local search (a light that moved a long way, or left the frame). See docs/ENGINE.md, "Measured clipped highlights".
public enum UnmatchedPolicy: String, Codable, Sendable, CaseIterable {
    /// No added energy.
    case noBoost
    /// A lower bound with 0 measured stops: the look's estimate applies there.
    case estimate
    /// As `estimate`, capped at the photo's median measured boost among sources of similar clipped area.
    case cappedEstimate

    /// The policy the comparison on the truth scenes chose (`UnmatchedPolicyProof`: within 0.01 stops of the truth
    /// map's source on night traffic, where the plain estimate is 3.3–3.75 stops over and no boost 5.3–5.4 under).
    public static let measuredBest = UnmatchedPolicy.cappedEstimate
}

import Foundation

/// Read-only lookups the lab build (MOV-179) shows beside its controls; lab-only, deletable with the lab's other files.
extension Adjustments {
    /// The green layer's share of red's halation on this edit's stock, which the lab's green share rests at.
    public var halationGreenShare: Double { model.halationGreenShare }

    /// The causes this edit's light leak variation draws on a frame of `aspect` (short side over long side), one name per
    /// record in draw order, so a cause can repeat (`LightLeak.causes`).
    public func lightLeakCauses(aspect: Double) -> [String] {
        LightLeak.records(variation: lightLeakVariation.clamped(to: Self.lightLeakVariationRange), aspect: aspect).map(\.cause)
    }
}

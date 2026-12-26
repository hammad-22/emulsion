import EmulsionCore
import EmulsionKit
import Foundation

/// What the lab build (MOV-179) renders a photo with: the photo's ordinary edit and the engine tuning being judged.
/// The tuning never enters `Adjustments`, a `Recipe` or the library. See Packages/EmulsionKit/NOTES.md, "Lab".
public struct LabEdit: Codable, Hashable, Sendable {
    public var adjustments: Adjustments
    public var tuning: LabTuning

    public init(adjustments: Adjustments = Adjustments(), tuning: LabTuning = .approved) {
        self.adjustments = adjustments
        self.tuning = tuning
    }

    public func clamped() -> LabEdit {
        LabEdit(adjustments: adjustments.clamped(), tuning: tuning.clamped())
    }

    /// The group's controls back to `reference` (the look's values) with the approved tuning, and what the group has no
    /// ruler for: grain's seed offset, halation's film backing (the editor's menu, MOV-143).
    public mutating func resetToApproved(_ group: LabControlGroup, reference: Adjustments) {
        var restAdjustments = reference
        // On this edit's stock, so a green share at the stock's own rests at nil.
        restAdjustments.stock = adjustments.stock
        let rest = LabEdit(adjustments: restAdjustments, tuning: .approved)
        for control in group.allControls { self[keyPath: control.keyPath] = rest[keyPath: control.keyPath] }
        switch group {
        case .grain: tuning.grain.seedOffset = rest.tuning.grain.seedOffset
        case .halation: adjustments.backing = rest.adjustments.backing
        case .lightLeak: break
        }
    }

    /// Another grain pattern: the next seed offset, wrapping within `PrintGrainTuning.seedOffsetRange`. The photo's own
    /// seed is untouched.
    public mutating func reseedGrain() {
        let range = PrintGrainTuning.seedOffsetRange
        tuning.grain.seedOffset = tuning.grain.seedOffset >= range.upperBound ? range.lowerBound : tuning.grain.seedOffset + 1
    }

    /// The causes the light leak's variation draws on a frame of `aspect` (short side over long side), in draw order,
    /// repeats collapsed with a count: "gate seal ×2".
    public func lightLeakCauses(aspect: Double) -> [String] {
        let causes = adjustments.lightLeakCauses(aspect: aspect)
        var counts: [String: Int] = [:]
        for cause in causes { counts[cause, default: 0] += 1 }
        var seen: Set<String> = []
        return causes.compactMap { cause in
            guard seen.insert(cause).inserted, let count = counts[cause] else { return nil }
            return count > 1 ? "\(cause) ×\(count)" : cause
        }
    }
}

extension LabEdit {
    /// The green layer's share of the glow as shown: the tuning's, else the stock's own; set to the stock's own, the
    /// tuning stores nil again.
    var greenShare: Double {
        get { tuning.halation.greenShare ?? adjustments.halationGreenShare }
        set { tuning.halation.greenShare = newValue == adjustments.halationGreenShare ? nil : newValue }
    }

    /// The assumed frame width, snapped to the nearest width the lab offers.
    var frameWidthMillimetres: Double {
        get { tuning.halation.frameWidthMillimetres }
        set { tuning.halation.frameWidthMillimetres = Self.nearest(newValue, in: HalationTuning.frameWidthsMillimetres) }
    }

    /// The light leak's variation as a ruler value, rounded to a whole variation.
    var lightLeakVariation: Double {
        get { Double(adjustments.lightLeakVariation) }
        set {
            guard newValue.isFinite else { return }
            let range = Adjustments.lightLeakVariationRange
            let clamped = min(max(newValue.rounded(), Double(range.lowerBound)), Double(range.upperBound))
            adjustments.lightLeakVariation = Int(clamped)
        }
    }

    static func nearest(_ value: Double, in allowed: [Double]) -> Double {
        allowed.min { abs($0 - value) < abs($1 - value) } ?? value
    }
}

import EmulsionCore
import EmulsionKit
import Foundation

/// What holding the photo shows in the lab (MOV-179): the original, or the same edit with effects taken out.
public enum LabHoldMode: String, CaseIterable, Codable, Sendable {
    case original, withoutEffects, withoutHalation, withoutGrain

    public var title: String {
        switch self {
        case .original: "Original"
        case .withoutEffects: "Without effects"
        case .withoutHalation: "Without halation"
        case .withoutGrain: "Without grain"
        }
    }

    /// The edit to render while holding; nil shows the original. Taking out effects leaves everything else, scan toning
    /// included, as it is.
    public func edit(holding edit: LabEdit) -> LabEdit? {
        guard let effects = effectsTakenOut else { return nil }
        var held = edit
        held.adjustments = effects.reduce(edit.adjustments) { adjustments, effect in effect.off(adjustments) }
        return held
    }

    private var effectsTakenOut: [LabIsolatedEffect]? {
        switch self {
        case .original: nil
        case .withoutEffects: LabIsolatedEffect.allCases
        case .withoutHalation: [.halation]
        case .withoutGrain: [.grain]
        }
    }
}

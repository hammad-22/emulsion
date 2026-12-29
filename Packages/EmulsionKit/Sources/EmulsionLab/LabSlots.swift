import EmulsionCore
import EmulsionKit
import Foundation

/// Two saved lab edits to flip between (MOV-179). Switching applies a slot's adjustments and tuning but keeps the
/// photo's own grain seed and white balance, as `Recipe.applying(to:)` does.
public struct LabSlots: Codable, Hashable, Sendable {
    public enum Slot: String, CaseIterable, Codable, Sendable {
        case a, b

        public var title: String { rawValue.uppercased() }
    }

    public var a: LabEdit?
    public var b: LabEdit?
    /// The slot last switched to or saved; nil before either.
    public var active: Slot?

    public init(a: LabEdit? = nil, b: LabEdit? = nil, active: Slot? = nil) {
        self.a = a
        self.b = b
        self.active = active
    }

    public mutating func save(_ edit: LabEdit, to slot: Slot) {
        switch slot {
        case .a: a = edit
        case .b: b = edit
        }
        active = slot
    }

    public func edit(for slot: Slot) -> LabEdit? {
        switch slot {
        case .a: a
        case .b: b
        }
    }

    /// The slot's edit applied to `current`: its adjustments and tuning, `current`'s seed, white balance and framing.
    public func applying(_ slot: Slot, to current: LabEdit) -> LabEdit? {
        guard var saved = edit(for: slot) else { return nil }
        saved.adjustments.seed = current.adjustments.seed
        saved.adjustments.whiteBalance = current.adjustments.whiteBalance
        saved.adjustments.framing = current.adjustments.framing
        return saved
    }

    /// Switches to the other saved slot (A first) and returns `current` with it applied; nil, changing nothing, when no
    /// other slot is saved.
    public mutating func toggle(applyingTo current: LabEdit) -> LabEdit? {
        let next: Slot = active == .a ? .b : .a
        let target = edit(for: next) != nil ? next : (active == nil && b != nil ? .b : nil)
        guard let target, let applied = applying(target, to: current) else { return nil }
        active = target
        return applied
    }
}

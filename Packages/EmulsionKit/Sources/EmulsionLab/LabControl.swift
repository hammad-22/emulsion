import EmulsionCore
import EmulsionKit
import Foundation

/// One lab parameter (MOV-179): its key path into a `LabEdit`, range, unit and an honest one-line note. Neutral, where
/// Reset and the ruler's detent return it, is the reference it rests on (`resting(on:)`: `LabSession.reference`, the
/// look's values with the approved tuning), else the editor's resting edit with the approved tuning. Plain English, not
/// localized: the lab is an internal tool.
public struct LabControl: EditControl {
    public enum Unit: String, Sendable {
        case stops, millimetres, multiplier, percent, number, wholeNumber
        /// Like the editor's amounts: the value × 100, no unit.
        case amount

        /// The unit as a readout writes it after the number; empty for amounts and plain numbers.
        public var symbol: String {
            switch self {
            case .stops: " stops"
            case .millimetres: " mm"
            case .multiplier: "×"
            case .percent: "%"
            case .number, .wholeNumber, .amount: ""
            }
        }

        var spoken: String {
            switch self {
            case .stops: " stops"
            case .millimetres: " millimetres"
            case .multiplier: " times"
            case .percent: " percent"
            case .number, .wholeNumber, .amount: ""
            }
        }
    }

    /// Stable across builds: readouts, logs and settings files name parameters by it.
    public let id: String
    public let title: String
    /// What the parameter is and how far to trust it ("Artistic.").
    public let note: String
    public let unit: Unit
    public let keyPath: WritableKeyPath<LabEdit, Double>
    public let range: ClosedRange<Double>
    public let increment: Double
    /// The only values the parameter takes, where it has a fixed set; the key path snaps to them.
    public let allowedValues: [Double]?
    /// Where the control rests, when set by `resting(on:)`.
    private var reference: LabEdit?

    init(
        id: String, title: String, note: String, unit: Unit, keyPath: WritableKeyPath<LabEdit, Double>, range: ClosedRange<Double>,
        increment: Double, allowedValues: [Double]? = nil
    ) {
        self.id = id
        self.title = title
        self.note = note
        self.unit = unit
        self.keyPath = keyPath
        self.range = range
        self.increment = increment
        self.allowedValues = allowedValues
    }

    /// The control resting on `reference`: its neutral is the reference's value.
    public func resting(on reference: LabEdit) -> LabControl {
        var control = self
        control.reference = reference
        return control
    }

    /// The reference's value, else the editor's resting edit's (the default edit on the edit's stock and process) with
    /// the approved tuning. On the edit's stock, as `LabEdit.resetToApproved` rests it, so a green share rests at the
    /// stock's own.
    public func neutral(in edit: LabEdit) -> Double {
        var rest = reference ?? LabEdit(adjustments: edit.adjustments.restingEdit, tuning: .approved)
        rest.adjustments.stock = edit.adjustments.stock
        return rest[keyPath: keyPath]
    }

    public func title(in edit: LabEdit) -> String { title }
    public func accessibilityLabel(in edit: LabEdit) -> String { title }

    /// For example "+0.50 stops", "0.127 mm", "1.00×", "12%", "35"; the same in every locale, so readouts compare.
    public func formatted(_ value: Double) -> String { number(value) + unit.symbol }

    public func accessibilityValue(_ value: Double) -> String { number(value) + unit.spoken }

    /// `value` within the range, on an allowed value where there are some, and whole for a whole number: what the key
    /// path stores.
    public func snapped(_ value: Double) -> Double {
        let clamped = min(range.upperBound, max(range.lowerBound, unit == .wholeNumber ? value.rounded() : value))
        return allowedValues.map { LabEdit.nearest(clamped, in: $0) } ?? clamped
    }

    private func number(_ value: Double) -> String {
        let signed = range.lowerBound < 0
        switch unit {
        case .amount, .percent: return Self.number(value * 100, fractionDigits: Self.fractionDigits(increment * 100), signed: signed)
        case .wholeNumber: return Self.number(value, fractionDigits: 0, signed: signed)
        case .stops, .millimetres, .multiplier, .number:
            return Self.number(value, fractionDigits: Self.fractionDigits(increment), signed: signed)
        }
    }

    /// The digits an increment needs: 0.005 → 3, 0.05 → 2, 1 → 0.
    static func fractionDigits(_ increment: Double) -> Int {
        guard increment > 0, increment.isFinite else { return 2 }
        return max(0, Int((-log10(increment) - 1e-9).rounded(.up)))
    }

    /// POSIX formatting (`String(format:)` ignores the locale), with no "-0".
    static func number(_ value: Double, fractionDigits: Int, signed: Bool) -> String {
        let scale = pow(10, Double(fractionDigits))
        let rounded = (value * scale).rounded() / scale
        let digits = String(format: "%.\(fractionDigits)f", abs(rounded))
        if rounded < 0 { return "-" + digits }
        return signed && rounded > 0 ? "+" + digits : digits
    }
}

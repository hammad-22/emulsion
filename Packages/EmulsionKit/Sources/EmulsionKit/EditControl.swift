import EmulsionCore

/// What an editor ruler needs of a control, whatever value it edits: the editor's `AdjustmentControl` edits
/// `Adjustments`, the lab build's `LabControl` a `LabEdit`, so one ruler can draw both.
public protocol EditControl: Identifiable where ID == String {
    associatedtype Edit
    var keyPath: WritableKeyPath<Edit, Double> { get }
    var range: ClosedRange<Double> { get }
    /// A visible ruler tick and an accessible adjustment step.
    var increment: Double { get }
    /// Where the ruler centres and Reset returns the control in `edit`.
    func neutral(in edit: Edit) -> Double
    func title(in edit: Edit) -> String
    func accessibilityLabel(in edit: Edit) -> String
    /// The readout, with its unit.
    func formatted(_ value: Double) -> String
    func accessibilityValue(_ value: Double) -> String
}

extension AdjustmentControl: EditControl {
    public func title(in edit: Adjustments) -> String { title(for: edit.process) }
    public func accessibilityLabel(in edit: Adjustments) -> String { accessibilityLabel(for: edit.process) }
}

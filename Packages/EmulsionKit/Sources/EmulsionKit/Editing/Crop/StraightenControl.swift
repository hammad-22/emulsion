import EmulsionCore
import Foundation

/// The crop screen's straighten ruler.
public struct StraightenControl: EditControl {
    public let id = "straighten"
    public let increment = 1.0
    public let range = Framing.straightenRange

    public init() {}

    public var keyPath: WritableKeyPath<CropDraft, Double> { \.straightenDegrees }
    public func neutral(in draft: CropDraft) -> Double { 0 }
    public func title(in draft: CropDraft) -> String { "Straighten" }
    public func accessibilityLabel(in draft: CropDraft) -> String { "Straighten" }

    public func formatted(_ value: Double) -> String {
        rounded(value).formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) + "°"
    }

    public func accessibilityValue(_ value: Double) -> String {
        let degrees = abs(rounded(value)).formatted(.number.precision(.fractionLength(0...1)))
        return rounded(value) == 0 ? "Level" : "\(degrees) degrees \(value > 0 ? "clockwise" : "counterclockwise")"
    }

    /// What the readout shows, so a hair's turn never reads "−0.0°".
    private func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 + 0 }
}

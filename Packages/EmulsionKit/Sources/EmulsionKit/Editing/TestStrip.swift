import EmulsionCore

/// Five virtual prints of one negative, varying a single setting around its current value.
public enum TestStrip: CaseIterable, Sendable {
    case exposure, warmth, grain

    private var parameter: WritableKeyPath<Adjustments, Double> {
        switch self {
        case .exposure: \.exposure
        case .warmth: \.warmth
        case .grain: \.grain
        }
    }

    private var range: ClosedRange<Double> {
        switch self {
        case .exposure: Adjustments.exposureRange
        case .warmth: Adjustments.balanceRange
        case .grain: Adjustments.amountRange
        }
    }

    public func value(in edit: Adjustments) -> Double { edit[keyPath: parameter] }

    /// Shift the strip at an endpoint to keep all five prints distinct.
    public func prints(of edit: Adjustments) -> [Adjustments] {
        let span = range.upperBound - range.lowerBound
        let spacing = span / (self == .grain ? 5 : 8)
        let current = value(in: edit)
        let below = Int(((current - range.lowerBound) / spacing).rounded(.down))
        let above = Int(((range.upperBound - current) / spacing).rounded(.down))
        let center = min(below, max(2, 4 - above))
        return (0..<5).map { index in
            var print = edit
            print[keyPath: parameter] = min(range.upperBound, max(range.lowerBound, current + Double(index - center) * spacing))
            return print
        }
    }
}

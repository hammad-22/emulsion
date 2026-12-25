extension Collection<Double> {
    /// nil when empty, so a missing measurement never reads as 0.
    var median: Double? {
        guard !isEmpty else { return nil }
        let sorted = sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? 0.5 * (sorted[mid - 1] + sorted[mid]) : sorted[mid]
    }

    /// nil when empty.
    var mean: Double? { isEmpty ? nil : reduce(0, +) / Double(count) }
}

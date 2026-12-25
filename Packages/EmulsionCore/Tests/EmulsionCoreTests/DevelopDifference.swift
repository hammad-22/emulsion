import Testing
import simd

/// How far apart two developments of one file at one setting are. They needn't be bit-identical: a critical memory
/// warning makes Core Image round the RAW decode's intermediates differently for the rest of the process (MOV-166,
/// docs/CONSTANTS.md "DevelopDifference"), so one can land on each side of it.
struct DevelopDifference {
    /// The worst pixel, in half-float steps of the frame's brightest value: intermediates round at that scale, so a
    /// near-black channel next to bright light can move by many steps of its own.
    let worstSteps: Double
    /// The worst channel mean, relative to the brightest channel's.
    let worstMean: Double

    static let stepsTolerance = 2.0
    static let meanTolerance = 5e-4
    static let anchorToleranceStops = 2e-5

    var isRounding: Bool { worstSteps <= Self.stepsTolerance && worstMean <= Self.meanTolerance }

    init(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) {
        guard a.count == b.count, !b.isEmpty else {
            (worstSteps, worstMean) = (.infinity, .infinity)
            return
        }
        let worst = zip(a, b).map { abs($0 - $1).max() }.max() ?? .nan
        worstSteps = worst / RAWDevelopSupport.maxValue(b) / RAWDevelopSupport.halfFloatStep
        let (meanA, meanB) = (a.reduce(.zero, +) / Double(a.count), b.reduce(.zero, +) / Double(b.count))
        worstMean = abs(meanA - meanB).max() / meanB.max()
    }
}

func expectSameAnchor(_ a: Double, _ b: Double, _ context: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(a - b) < DevelopDifference.anchorToleranceStops, "\(context) \(a) and \(b) stops", sourceLocation: sourceLocation)
}

func expectSameDevelop(
    _ a: [SIMD3<Double>], _ b: [SIMD3<Double>], _ context: String = "", sourceLocation: SourceLocation = #_sourceLocation
) {
    let difference = DevelopDifference(a, b)
    #expect(
        difference.isRounding,
        "\(context) worst pixel \(difference.worstSteps) half-float steps of the brightest, worst mean \(difference.worstMean)",
        sourceLocation: sourceLocation)
}

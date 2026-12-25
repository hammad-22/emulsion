import Testing
import simd

/// How far apart two developments of one file at one setting are. They needn't be bit-identical: a critical memory
/// warning makes Core Image round the RAW decode's intermediates differently for the rest of the process (MOV-166,
/// docs/CONSTANTS.md "DevelopDifference"), so one can land on each side of it.
struct DevelopDifference {
    /// The worst pixel's difference as a share of what rounding explains: `pixelSteps` half-float steps of that pixel's
    /// brightest channel, plus `darkFloor`.
    let worstPixel: Double
    /// The worst channel mean, relative to the brightest channel's.
    let worstMean: Double

    static let pixelSteps = 2.0
    static let darkFloor = 5e-4
    static let meanTolerance = 5e-4
    static let patchTolerance = 0.003
    static let patchFloor = 0.01
    static let anchorToleranceStops = 2e-5

    var isRounding: Bool { worstPixel <= 1 && worstMean <= Self.meanTolerance }

    /// The worst patch mean, relative to that patch's brightest channel.
    static func worstPatch(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double {
        guard areComparable(a, b) else { return .infinity }
        return zip(a, b).map { abs($0 - $1).max() / max($1.max(), patchFloor) }.max() ?? .infinity
    }

    /// SIMD's `max()` skips NaN, so without this a broken channel would pass unnoticed.
    private static func areComparable(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Bool {
        a.count == b.count && !b.isEmpty && (a + b).allSatisfy { $0.sum().isFinite }
    }

    init(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) {
        guard Self.areComparable(a, b) else {
            (worstPixel, worstMean) = (.infinity, .infinity)
            return
        }
        worstPixel =
            zip(a, b).map { a, b in
                abs(a - b).max() / (Self.pixelSteps * RAWDevelopSupport.halfFloatStep * max(b.max(), 0) + Self.darkFloor)
            }.max() ?? .infinity
        let (meanA, meanB) = (a.reduce(.zero, +) / Double(a.count), b.reduce(.zero, +) / Double(b.count))
        worstMean = abs(meanA - meanB).max() / meanB.max()
    }
}

func expectSameAnchor(_ a: Double, _ b: Double, _ context: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(a - b) < DevelopDifference.anchorToleranceStops, "\(context) \(a) and \(b) stops", sourceLocation: sourceLocation)
}

/// Patch means average the rounding out, so they are held to a tighter limit.
func expectSamePatches(
    _ a: [SIMD3<Double>], _ b: [SIMD3<Double>], _ context: String = "", sourceLocation: SourceLocation = #_sourceLocation
) {
    let worst = DevelopDifference.worstPatch(a, b)
    #expect(worst <= DevelopDifference.patchTolerance, "\(context) worst patch \(worst)", sourceLocation: sourceLocation)
}

/// `a` is `b` times `gain`: every pixel, and every patch, where a dark one's error can't hide.
func expectSameDevelop(
    _ a: RAWDevelopSupport.Developed, _ b: RAWDevelopSupport.Developed, gain: Double = 1, _ context: String = "",
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let difference = DevelopDifference(a.pixels, b.pixels.map { $0 * gain })
    #expect(difference.isRounding, "\(context) \(difference)", sourceLocation: sourceLocation)
    expectSamePatches(a.means, b.means.map { $0 * gain }, context, sourceLocation: sourceLocation)
}

struct DevelopDifferenceTests {
    static let frame = [SIMD3(4.0, 2, 1), SIMD3(0.011, 0.01, 0.009), SIMD3(0.2, 0.3, 0.1), SIMD3(repeating: 0.5)]

    @Test func roundingPasses() {
        var rounded = Self.frame
        rounded[0].z += RAWDevelopSupport.halfFloatStep
        #expect(DevelopDifference(rounded, Self.frame).isRounding)
    }

    @Test func anErrorInTheDarkestPixelIsNotRounding() {
        var wrong = Self.frame
        wrong[1].x += 0.001
        #expect(!DevelopDifference(wrong, Self.frame).isRounding)
    }

    @Test(arguments: 0..<3)
    func oneBrokenChannelIsNotRounding(channel: Int) {
        for broken in [Double.nan, .infinity] {
            var wrong = Self.frame
            wrong[2][channel] = broken
            #expect(!DevelopDifference(wrong, Self.frame).isRounding)
            #expect(!DevelopDifference(Self.frame, wrong).isRounding)
            #expect(DevelopDifference.worstPatch(wrong, Self.frame) == .infinity)
        }
    }

    @Test func aDarkPatchOffByTwoPercentIsNotRounding() {
        var wrong = Self.frame
        wrong[1] *= 1.02
        #expect(DevelopDifference.worstPatch(wrong, Self.frame) > DevelopDifference.patchTolerance)
    }
}

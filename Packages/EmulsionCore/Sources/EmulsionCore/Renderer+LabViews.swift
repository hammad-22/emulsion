import CoreImage

/// An effect the lab build (MOV-179) can show on its own.
public enum LabIsolatedEffect: String, CaseIterable, Sendable {
    case halation, grain, lightLeak

    public static let gainStopsRange = -2.0...8.0
    /// What the view shows where the effect adds nothing: mid-gray, display light.
    static let flatValue = 0.18

    /// `adjustments` with this effect off: its amount at 0, everything else as it is.
    public func off(_ adjustments: Adjustments) -> Adjustments {
        var a = adjustments
        switch self {
        case .halation: a.halation = 0
        case .grain: a.grain = 0
        case .lightLeak: a.lightLeak = 0
        }
        return a
    }

    /// The view of one pixel (kernel `labDifference`'s mirror): the signed change `on` − `off`, × 2^gainStops, around
    /// `flatValue`.
    static func view(on: SIMD3<Double>, off: SIMD3<Double>, gainStops: Double) -> SIMD3<Double> {
        flatValue + gain(stops: gainStops) * (on - off)
    }

    static func gain(stops: Double) -> Double { pow(2, stops.clamped(to: gainStopsRange)) }
}

extension Renderer {
    /// What `effect` adds to the picture: the render minus the same render with that effect off, shown around
    /// mid-gray and amplified by `gainStops`, in the working space. Signed, because an effect can also darken: halation
    /// adds light to the red and green layers but lowers the print around it through its normalization. Film process
    /// only: the digicam process's controls are other effects (sensor noise, in-camera processing), so it throws.
    public func render(
        _ negative: Negative, _ adjustments: Adjustments, isolating effect: LabIsolatedEffect, gainStops: Double = 0,
        tuning: LabTuning = .approved
    ) throws -> CIImage {
        guard adjustments.process == .film else { throw EmulsionError.renderFailed }
        // Each render into its own half-float buffer, then the difference. As one graph, fused, the grain came out up to
        // 2e-3 off the plain render where a light leak is strong; with the renders as intermediates, Core Image still
        // evaluated it one of two ways depending on what the shared context had rendered before or beside it, up to 10
        // codes apart in the grain view (LabViewTests.theViewTheAppShowsIsTheDifferenceOfTheTwoRenders).
        let on = try materialized(render(negative, adjustments, tuning: tuning))
        let off = try materialized(render(negative, effect.off(adjustments), tuning: tuning))
        let gain = LabIsolatedEffect.gain(stops: gainStops)
        return try kernels.run(kernels.labDifference, on.extent, [on, off, gain, LabIsolatedEffect.flatValue])
    }
}

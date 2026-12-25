import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// Mac timing of the Tungsten 800 render with a measured highlight energy map against the estimate (MOV-158), as
/// `PerformanceProbe` times the estimate. Opt-in: EMULSION_PERF=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil, "set EMULSION_PERF=1 to run"))
struct MeasuredHalationProbe {
    @Test func measuredMapTimings() throws {
        let r = try Renderer()
        var look = CuratedLooks.tungsten800
        look.seed = 2
        for (w, h) in [(1600, 1200), (4032, 3024)] {
            let scene = Fixtures.image(width: 64, height: 48, space: SceneFixtures.linear) { x, y in
                SIMD3(Float(x) / 16, Float(y) / 24, 0.18)
            }
            .samplingLinear().transformed(by: CGAffineTransform(scaleX: CGFloat(w) / 64, y: CGFloat(h) / 48))
            .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
            let negative = try r.materialize(Negative(image: scene, contract: .sceneReferred, clipLevel: 2)).withoutGlowCache
            let trueLight = negative.image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 3])
            func map(saturated: Bool) throws -> HighlightEnergyMap {
                let mask = CIImage(color: saturated ? .white : .black).cropped(to: negative.image.extent)
                return try r.kernels.highlightEnergyMap(
                    scene: negative.image, trueLight: trueLight, saturated: mask, clipLevel: 2, source: .darkFrame, ceilingStops: 3)
            }
            let start = ContinuousClock.now
            let measured = try map(saturated: false)
            let buildMilliseconds = (ContinuousClock.now - start).milliseconds
            for (label, n) in [
                ("estimate", negative), ("measured map", negative.withHighlightEnergy(measured)),
                ("measured map, all lower bounds", negative.withHighlightEnergy(try map(saturated: true))),
            ] {
                let times = try (0..<5).map { _ in
                    let start = ContinuousClock.now
                    _ = try r.cgImage(try r.render(n, look)).dataProvider?.data
                    return (ContinuousClock.now - start).milliseconds
                }
                print(
                    String(
                        format: "%dx%d tungsten 800, %@: median %.1f ms (first %.1f)", w, h, label, times.dropFirst().sorted()[2], times[0])
                )
            }
            print(String(format: "%dx%d map build (GPU, read back): %.1f ms", w, h, buildMilliseconds))
        }
    }
}

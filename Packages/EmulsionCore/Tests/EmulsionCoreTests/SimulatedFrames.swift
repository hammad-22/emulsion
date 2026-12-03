import CoreImage
import EmulsionFixtures
import Foundation
import simd

@testable import EmulsionCore

/// A truth scene's main frame and dark frames through `SimulatedSensor`, as the developed frames `HighlightMeasurer`
/// reads (MOV-158). Dark frames see `Scene.darkTruth` (lights that moved) and may be exposed off their nominal stops.
struct SimulatedFrames {
    struct DarkFrameCapture {
        let nominalStops: Double
        /// The actual exposure over the nominal one, as a factor (1.05 is 5% brighter than Exif says).
        var exposureError = 1.0
    }

    let scene: HighlightTruthScenes.Scene
    let main: [SIMD3<Float>]
    let darkFrames: [[SIMD3<Float>]]
    let captures: [DarkFrameCapture]

    init(
        _ scene: HighlightTruthScenes.Scene, darkFrames captures: [DarkFrameCapture], addsNoise: Bool = true,
        shift: (dx: Int, dy: Int) = (0, 0)
    ) {
        let sensor = SimulatedSensor(width: scene.width, height: scene.height)
        let clip = HighlightTruthScenes.clipLevel
        self.scene = scene
        self.captures = captures
        main = sensor.capture(
            truth: scene.truth, exposureStops: 0, clipLevel: clip, readNoise: HighlightCapture.readNoise, seed: HighlightCapture.mainSeed,
            addsNoise: addsNoise)
        darkFrames = captures.map { capture in
            sensor.capture(
                truth: scene.darkTruth, exposureStops: -capture.nominalStops + log2(capture.exposureError), clipLevel: clip,
                readNoise: HighlightCapture.readNoise, seed: HighlightCapture.mainSeed + UInt64(capture.nominalStops * 16), shift: shift,
                addsNoise: addsNoise)
        }
    }

    static func image(_ pixels: [SIMD3<Float>], scene: HighlightTruthScenes.Scene) -> CIImage {
        MeasuredHalationTests.image(pixels, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
    }

    var mainFrame: HighlightMeasurer.Frame {
        HighlightMeasurer.Frame(image: Self.image(main, scene: scene), clipLevel: HighlightTruthScenes.clipLevel, nominalStops: 0)
    }

    var darkMeasurementFrames: [HighlightMeasurer.Frame] {
        zip(darkFrames, captures).map { pixels, capture in
            HighlightMeasurer.Frame(
                image: Self.image(pixels, scene: scene), clipLevel: HighlightTruthScenes.clipLevel, nominalStops: capture.nominalStops)
        }
    }

    func measure(_ policy: UnmatchedPolicy) throws -> HighlightMeasurer.Result {
        try HighlightMeasurer(kernels: EmulsionTestCase.kernels).measure(
            main: mainFrame, darkFrames: darkMeasurementFrames, unmatched: policy, fullSizeScale: 1)
    }

    /// The main frame as a scene-referred negative clipped at the scene's clip level.
    var negative: Negative {
        Negative(image: Self.image(main, scene: scene), contract: .sceneReferred, clipLevel: HighlightTruthScenes.clipLevel)
    }

    /// The map of the main frame against its own truth: nothing saturated, nothing moved.
    func truthMap() throws -> HighlightEnergyMap {
        let zeros = [SIMD3<Float>](repeating: .zero, count: main.count)
        return try EmulsionTestCase.kernels.highlightEnergyMap(
            scene: Self.image(main, scene: scene), trueLight: Self.image(scene.truth, scene: scene),
            saturated: Self.image(zeros, scene: scene), clipLevel: HighlightTruthScenes.clipLevel, source: .darkFrame,
            ceilingStops: HighlightEnergyMap.maxStops)
    }

    /// RGBA floats, top row first, as `Kernels.floats` reads them back.
    static func rgba(_ pixels: [SIMD3<Float>]) -> [Float] { pixels.flatMap { [$0.x, $0.y, $0.z, 1] } }
}

import EmulsionFixtures
import Foundation
import simd

@testable import EmulsionCore

/// A main frame and dark frames of a truth scene through `SimulatedSensor`, merged into the true light, and the map
/// measured from them (MOV-158).
struct HighlightCapture {
    /// Read noise (linear) for the simulated captures: a placeholder, not a device measurement.
    static let readNoise = 0.0005
    /// A dark-frame pixel at or above this share of the clip in any channel counts as saturated.
    static let darkFrameSaturationShare = 0.98
    static let mainSeed: UInt64 = 1

    let main: [SIMD3<Float>]
    /// The merged measurement of the true light, and where even its darkest frame saturated.
    let trueLight: [SIMD3<Float>]
    let saturated: [Bool]
    let map: HighlightEnergyMap
}

extension HighlightTruthScenes.Scene {
    func capture(darkFrameStops: Double, addsNoise: Bool, shift: (dx: Int, dy: Int) = (0, 0)) -> HighlightCapture {
        capture(darkFrames: [darkFrameStops], addsNoise: addsNoise, shift: shift)
    }

    /// Dark frames `darkFrames` stops under the main frame (all shifted by `shift`); each pixel's true light comes from
    /// the least dark frame that did not saturate, and is saturated only if the darkest did.
    func capture(darkFrames: [Double], addsNoise: Bool, shift: (dx: Int, dy: Int) = (0, 0)) -> HighlightCapture {
        let sensor = SimulatedSensor(width: width, height: height)
        let clip = HighlightTruthScenes.clipLevel
        let main = sensor.capture(
            truth: truth, exposureStops: 0, clipLevel: clip, readNoise: HighlightCapture.readNoise, seed: HighlightCapture.mainSeed,
            addsNoise: addsNoise)
        let saturationLevel = Float(HighlightCapture.darkFrameSaturationShare * clip)
        var trueLight = [SIMD3<Float>](repeating: .zero, count: truth.count)
        var saturated = [Bool](repeating: true, count: truth.count)
        for (index, stops) in darkFrames.sorted(by: >).enumerated() {
            let dark = sensor.capture(
                truth: darkTruth, exposureStops: -stops, clipLevel: clip, readNoise: HighlightCapture.readNoise,
                seed: HighlightCapture.mainSeed + UInt64(stops * 16), shift: shift, addsNoise: addsNoise)
            let gain = Float(exp2(stops))
            for i in dark.indices where index == 0 || dark[i].max() < saturationLevel {
                trueLight[i] = dark[i] * gain
                saturated[i] = dark[i].max() >= saturationLevel
            }
        }
        let map = HighlightEnergyMap.measured(
            scene: main, trueLight: trueLight, saturated: saturated, width: width, height: height, clipLevel: clip,
            source: .darkFrame, ceilingStops: darkFrames.max() ?? 0)
        return HighlightCapture(main: main, trueLight: trueLight, saturated: saturated, map: map)
    }
}

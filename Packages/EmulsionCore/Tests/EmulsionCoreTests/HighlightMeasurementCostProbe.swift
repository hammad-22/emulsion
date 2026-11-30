import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// What measuring clipped highlights costs on this Mac (MOV-158): time for 12 MP and 48 MP-size main frames with two
/// 12 MP dark frames, and the encoded map's size. Opt-in: `EMULSION_PERF=1`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_PERF"] == "1"), .serialized)
struct HighlightMeasurementCostProbe {
    private static var developer: Developer { EmulsionTestCase.sharedRenderer.developer }
    private static let camera = SyntheticDNG.sRGBCameraFromXYZ
    private static let neutral = SyntheticDNG.neutral(chromaticity: SyntheticDNG.d65Chromaticity, cameraFromXYZ: camera)

    /// nightLamps stretched over `width` × `height` (nearest neighbour), `stops` under the main frame.
    private static func dng(_ mosaic: SyntheticDNG.Mosaic, width: Int, height: Int, stops: Double) -> Data {
        let scene = HighlightTruthScenes.nightLamps()
        let scale = exp2(-stops) / HighlightTruthScenes.clipLevel
        return SyntheticDNG(mosaic: mosaic, width: width, height: height, asShotNeutral: neutral, cameraFromXYZ: camera).data { x, y in
            let light = scene.truth[(y * scene.height / height) * scene.width + x * scene.width / width]
            return SyntheticDNG.camera(linearSRGB: SIMD3<Double>(light) * scale, cameraFromXYZ: camera)
        }
    }

    @Test(arguments: [("12 MP Bayer", SyntheticDNG.Mosaic.bayerRGGB, 4032, 3024), ("48 MP linear", .linearRGB, 8064, 6048)])
    func measurementTime(_ name: String, _ mosaic: SyntheticDNG.Mosaic, _ width: Int, _ height: Int) throws {
        let main = Self.dng(mosaic, width: width, height: height, stops: 0)
        let darkFrames = [5.0, 10].map { DarkFrame(data: Self.dng(.bayerRGGB, width: 4032, height: 3024, stops: $0), exposureStops: $0) }
        var times = [Double]()
        for _ in 0..<3 {
            let measurement = try #require(try Self.developer.measureHighlights(main: main, darkFrames: darkFrames))
            times.append(measurement.report.buildMilliseconds)
        }
        print(
            "Measurement time, \(name) main + two 12 MP Bayer dark frames (Mac): "
                + times.map { String(format: "%.0f ms", $0) }.joined(separator: ", "))
    }

    @Test func mapSizes() throws {
        var lines = ["Encoded map sizes (bytes), measured from dark frames {5,10} with .estimate"]
        let scenes = [
            HighlightTruthScenes.nightLamps(), HighlightTruthScenes.nightTraffic(), HighlightTruthScenes.daylightSmallBulbs(),
            HighlightTruthScenes.clippedSky(),
        ]
        for scene in scenes + [HighlightTruthScenes.nightLamps().upsampled(by: 4), HighlightTruthScenes.clippedSky().upsampled(by: 4)] {
            let frames = SimulatedFrames(scene, darkFrames: [.init(nominalStops: 5), .init(nominalStops: 10)])
            let map = try frames.measure(.estimate).map
            let capped = try frames.measure(.cappedEstimate).map
            lines.append("  \(scene.name) \(map.width)x\(map.height): \(try map.encoded().count) (capped \(try capped.encoded().count))")
        }
        var random = SystemRandomNumberGenerator()
        let (width, height) = (1024, 768)
        let values = (0..<width * height * 4).map { i in
            i % 4 == 3 ? Float.random(in: 0...1, using: &random) : exp2(Float.random(in: -16...15, using: &random))
        }
        let worst = HighlightEnergyMap(
            width: width, height: height, imageWidth: 2048, imageHeight: 1536, values: values, source: .darkFrame, ceilingStops: 10,
            clippedShare: 1, lowerBoundShare: 1, unmatchedShare: 0,
            lowerBoundCeilingStops: (0..<width * height).map { _ in Float.random(in: 0...15) })
        lines.append("  worst case (random cells, with a ceiling) 1024x768: \(try worst.encoded().count)")
        print(lines.joined(separator: "\n"))
    }
}

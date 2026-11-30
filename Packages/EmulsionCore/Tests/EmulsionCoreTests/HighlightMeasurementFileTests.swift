import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// `Developer.measureHighlights` end to end on files (MOV-158): synthetic DNGs of a truth scene (a linear "ProRAW"
/// main frame and Bayer dark frames) and synthetic gain-map stills.
struct HighlightMeasurementFileTests {
    private static var developer: Developer { EmulsionTestCase.sharedRenderer.developer }
    private static let camera = SyntheticDNG.sRGBCameraFromXYZ
    private static let neutral = SyntheticDNG.neutral(chromaticity: SyntheticDNG.d65Chromaticity, cameraFromXYZ: camera)

    /// A DNG of `scene`'s light `stops` darker than the main frame, camera value 1 at the scene's clip level.
    static func dng(_ scene: HighlightTruthScenes.Scene, _ mosaic: SyntheticDNG.Mosaic, stops: Double) -> Data {
        let light = stops == 0 ? scene.truth : scene.darkTruth
        let scale = exp2(-stops) / HighlightTruthScenes.clipLevel
        return SyntheticDNG(mosaic: mosaic, width: scene.width, height: scene.height, asShotNeutral: neutral, cameraFromXYZ: camera)
            .data { x, y in SyntheticDNG.camera(linearSRGB: SIMD3<Double>(light[y * scene.width + x]) * scale, cameraFromXYZ: camera) }
    }

    /// nightLamps as a linear DNG main frame and Bayer dark frames 5 and 10 stops under: each lamp's measured stops at
    /// its centre against log2(true light ÷ developed main frame) there.
    @Test func darkFrameDNGsRoundTrip() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let main = Self.dng(scene, .linearRGB, stops: 0)
        let darkFrames = [5.0, 10].map { DarkFrame(data: Self.dng(scene, .bayerRGGB, stops: $0), exposureStops: $0) }
        let measurement = try #require(try Self.developer.measureHighlights(main: main, darkFrames: darkFrames))
        let developed = try #require(Self.developer.rawDecoder(main, maxDimension: HighlightMeasurer.measurementLongEdge)).negative()
        let pixels = Kernels.floats(developed.image)
        let clip = try #require(developed.clipLevel)
        let report = measurement.report
        var lines = [
            "Dark-frame DNG round trip, nightLamps (linear main, Bayer {5,10}): \(report.measurementWidth)x\(report.measurementHeight),"
                + String(format: " %.0f ms, %d bytes", report.buildMilliseconds, report.mapBytes)
        ]
        for frame in report.darkFrames {
            lines.append(
                String(
                    format: "  frame %.1f: calibrated %.3f (%d px), shift (%.2f, %.2f) registered %@", frame.nominalStops,
                    frame.calibratedStops, frame.calibrationPixels, frame.registrationShiftX, frame.registrationShiftY,
                    frame.isRegistered ? "yes" : "no"))
        }
        for (name, x, y) in [("lamp r3 +9", 110, 110), ("lamp r8 +10", 260, 130), ("lamp r20 +8", 400, 170), ("tube +9", 61, 260)] {
            let i = (y * scene.width + x) * 4
            let developedMax = Double(max(pixels[i], pixels[i + 1], pixels[i + 2]))
            let trueMax = Double(scene.truth[y * scene.width + x].max()) / HighlightTruthScenes.clipLevel * clip
            let expected = log2(trueMax / developedMax)
            let measured = measurement.map.cell(atPixelX: x, y: y).stops.max()
            lines.append(String(format: "  %@: measured %.3f, expected %.3f stops", name, measured, expected))
            #expect(abs(measured - expected) < 0.35, "\(name): \(measured) vs \(expected)")
        }
        lines.append(
            String(
                format: "  shares measured %.3f lower bound %.3f unmatched %.3f", report.measuredShare, report.lowerBoundShare,
                report.unmatchedShare))
        print(lines.joined(separator: "\n"))
        #expect(report.source == .darkFrame && report.darkFrames.count == 2 && report.unmatchedPolicy == .measuredBest)
    }

    /// The map is measured at the as-shot white balance (D65 here) and reused at the develop's: added true light per lamp
    /// (sum over its box, all channels) with the as-shot map against a map measured at the render's white balance.
    /// Reported, not gated: the error is large (docs/ENGINE.md, "Measured clipped highlights", known limit).
    @Test(arguments: [CameraWhiteBalance(temperature: 5000, tint: 0), CameraWhiteBalance(temperature: 3200, tint: 10)])
    func aMapMeasuredAsShotAtAnotherWhiteBalance(other: CameraWhiteBalance) throws {
        let scene = HighlightTruthScenes.nightLamps()
        let main = Self.dng(scene, .linearRGB, stops: 0)
        let darkFrames = [5.0, 10].map { DarkFrame(data: Self.dng(scene, .bayerRGGB, stops: $0), exposureStops: $0) }
        let asShotMap = try #require(try Self.developer.measureHighlights(main: main, darkFrames: darkFrames)).map
        let otherMap = try #require(
            try Self.developer.measureHighlights(main: main, darkFrames: darkFrames, unmatched: .measuredBest, whiteBalance: other)
        ).map
        let decoder = try #require(Self.developer.rawDecoder(main, maxDimension: HighlightMeasurer.measurementLongEdge))
        func addedLight(_ whiteBalance: CameraWhiteBalance?, _ map: HighlightEnergyMap) throws -> [Double] {
            let negative = try decoder.negative(whiteBalance: whiteBalance)
            let plain = Kernels.floats(negative.image)
            let exposed = Kernels.floats(try EmulsionTestCase.sharedRenderer.exposedScene(negative.withHighlightEnergy(map), Adjustments()))
            let width = Int(negative.size.width)
            return scene.regions.map { region in
                var sum = 0.0
                for y in max(region.y.lowerBound - 4, 0)..<min(region.y.upperBound + 4, scene.height) {
                    for x in max(region.x.lowerBound - 4, 0)..<min(region.x.upperBound + 4, width) {
                        let i = (y * width + x) * 4
                        for c in 0..<3 { sum += Double(exposed[i + c] - plain[i + c]) }
                    }
                }
                return sum
            }
        }
        let asShot = try addedLight(nil, asShotMap)
        let reused = try addedLight(other, asShotMap)
        let measuredThere = try addedLight(other, otherMap)
        var lines = [
            String(
                format: "Map measured as shot, rendered at %.0f K tint %.0f (added light, sum over each lamp): %@",
                other.temperature, other.tint, "as shot | reused | measured there")
        ]
        for (i, region) in scene.regions.enumerated() {
            #expect(reused[i] > 0 && measuredThere[i] > 0, "\(region.name)")
            let error = reused[i] / measuredThere[i] - 1
            lines.append(
                String(
                    format: "  %@: %.1f | %.1f | %.1f (%+.2f%%)", region.name, asShot[i], reused[i], measuredThere[i], error * 100))
        }
        print(lines.joined(separator: "\n"))
    }

    @Test func aStillIsNotAMainFrame() throws {
        let still = try #require(GainMapFixtures.withoutGainMap(.jpeg))
        #expect(try Self.developer.measureHighlights(main: still, darkFrames: [DarkFrame(data: still, exposureStops: 5)]) == nil)
    }

    /// Where the SDR base is at display white, the measured stops are log2 of the patch's HDR ratio (1×, 2×, 4×, 8×);
    /// the 8× patch reaches the file's 3-stop headroom and is flagged a lower bound.
    @Test(arguments: GainMapHeadroomTests.clippedBaseFiles)
    func gainMapStopsAreThePatchRatios(_ file: GainMapHeadroomTests.GainMapFile) throws {
        let data = try #require(file.data())
        let measurement = try #require(try Self.developer.measureHighlights(gainMapIn: data))
        var found = [String]()
        for (i, level) in GainMapFixtures.patchLevels.enumerated() {
            let centre = GainMapFixtures.patchCenter(i)
            let cell = measurement.map.cell(atPixelX: centre.x, y: GainMapFixtures.height - 1 - centre.y)
            found.append(String(format: "%.0fx %.3f (b %.2f)", level, cell.stops.max(), cell.lowerBoundShare))
            #expect(abs(cell.stops.max() - log2(level)) < 0.1, "\(file) \(level)x: \(cell.stops)")
            #expect((cell.lowerBoundShare > 0.5) == (level >= exp2(GainMapFixtures.headroomStops)), "\(file) \(level)x share")
        }
        print("Gain map \(file.testDescription): " + found.joined(separator: ", "))
        let report = measurement.report
        #expect(report.source == .gainMap && report.unmatchedPolicy == nil && report.gainMapFormat == (file.kind == .iso ? .iso : .apple))
        #expect(abs((report.gainMapHeadroomStops ?? 0) - GainMapFixtures.headroomStops) < 0.05)
    }

    @Test func aStillWithoutAGainMapHasNoMeasurement() throws {
        for container in GainMapFixtures.Container.allCases {
            let data = try #require(GainMapFixtures.withoutGainMap(container))
            #expect(try Self.developer.measureHighlights(gainMapIn: data) == nil)
        }
    }
}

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

    /// nightLamps as a linear DNG main frame and Bayer dark frames 5 and 10 stops under: each lamp's measured light at its
    /// centre (stops over the clip level) against its true light's.
    @Test func darkFrameDNGsRoundTrip() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let main = Self.dng(scene, .linearRGB, stops: 0)
        let darkFrames = [5.0, 10].map { DarkFrame(data: Self.dng(scene, .bayerRGGB, stops: $0), exposureStops: $0) }
        let measurement = try #require(try Self.developer.measureHighlights(main: main, darkFrames: darkFrames))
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
            let expected = log2(Double(scene.truth[y * scene.width + x].max()) / HighlightTruthScenes.clipLevel)
            let measured = HighlightEnergyMap.stopsOverClip(measurement.map.cell(atPixelX: x, y: y).light)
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

    /// The map is measured at the as-shot white balance (D65 here) and carried to the develop's by the fitted
    /// `WhiteBalanceTransform`: added true light per lamp (sum over its box, all channels) within
    /// `MeasuredWhiteBalanceTests.acceptance` of a map measured at the render's white balance. The night scene has
    /// little colour, so the cone diagonal is chosen.
    @Test func aMapMeasuredAsShotAtAnotherWhiteBalance() throws {
        let results = try MeasuredWhiteBalanceTests.table(HighlightTruthScenes.nightLamps())
        for balance in results.dropFirst() {
            #expect(balance.transform.form == .coneDiagonal, "\(balance.name): \(balance.transform.conditioning)")
            for lamp in balance.lamps {
                #expect(lamp.carried > 0 && lamp.there > 0, "\(lamp.name)")
                #expect(abs(lamp.error) <= MeasuredWhiteBalanceTests.acceptance, "\(balance.name) \(lamp.name): \(lamp.error)")
            }
        }
    }

    @Test func aStillIsNotAMainFrame() throws {
        let still = try #require(GainMapFixtures.withoutGainMap(.jpeg))
        #expect(try Self.developer.measureHighlights(main: still, darkFrames: [DarkFrame(data: still, exposureStops: 5)]) == nil)
    }

    /// Where the SDR base is at display white, the measured light is the patch's HDR ratio (1×, 2×, 4×, 8×) times the clip;
    /// the 8× patch reaches the file's 3-stop headroom and is flagged a lower bound.
    @Test(arguments: GainMapHeadroomTests.clippedBaseFiles)
    func gainMapStopsAreThePatchRatios(_ file: GainMapHeadroomTests.GainMapFile) throws {
        let data = try #require(file.data())
        let measurement = try #require(try Self.developer.measureHighlights(gainMapIn: data))
        var found = [String]()
        for (i, level) in GainMapFixtures.patchLevels.enumerated() {
            let centre = GainMapFixtures.patchCenter(i)
            let cell = measurement.map.cell(atPixelX: centre.x, y: GainMapFixtures.height - 1 - centre.y)
            let stops = HighlightEnergyMap.stopsOverClip(cell.light)
            found.append(String(format: "%.0fx %.3f (b %.2f)", level, stops, cell.lowerBoundShare))
            #expect(abs(stops - log2(level)) < 0.1, "\(file) \(level)x: \(cell.light)")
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

import CoreImage
import EmulsionFixtures
import Foundation
import ImageIO
import Testing
import simd

@testable import EmulsionCore

/// Each step of measuring clipped highlights from dark frames (MOV-158), on simulated captures.
struct HighlightMeasurerTests {
    private static func exif(time: Double, iso: Int, fNumber: Double) -> [String: Any] {
        [
            kCGImagePropertyExifExposureTime as String: time, kCGImagePropertyExifISOSpeedRatings as String: [iso],
            kCGImagePropertyExifFNumber as String: fNumber,
        ]
    }

    @Test func exposureStopsComeFromTimeISOAndAperture() throws {
        let main = Self.exif(time: 1.0 / 60, iso: 400, fNumber: 1.8)
        let fiveStops = try #require(
            DarkFrame.exposureStops(mainMetadata: main, darkMetadata: Self.exif(time: 1.0 / 1920, iso: 400, fNumber: 1.8)))
        #expect(abs(fiveStops - 5) < 1e-9)
        let isoAndAperture = try #require(
            DarkFrame.exposureStops(mainMetadata: main, darkMetadata: Self.exif(time: 1.0 / 240, iso: 100, fNumber: 2.8)))
        #expect(abs(isoAndAperture - (4 + 2 * log2(2.8 / 1.8))) < 1e-9)
        let nested = [kCGImagePropertyExifDictionary as String: main]
        #expect(DarkFrame.exposureStops(mainMetadata: nested, darkMetadata: main) == 0)
        var missingAperture = main
        missingAperture[kCGImagePropertyExifFNumber as String] = nil
        #expect(DarkFrame.exposureStops(mainMetadata: main, darkMetadata: missingAperture) == nil)
    }

    /// A dark frame really 5.3 stops under a daylight main frame, whose Exif says 5, is calibrated against the main
    /// frame; one really 9.7 stops under a night main frame, whose Exif says 10, against an exact 5-stop frame (only
    /// lamps are bright enough in it). Both within 0.02 stops, noise on.
    @Test func calibrationRecoversAWrongNominalRatio() throws {
        let clip = HighlightTruthScenes.clipLevel
        let daylight = SimulatedFrames(
            HighlightTruthScenes.daylightSmallBulbs(), darkFrames: [.init(nominalStops: 5, exposureError: exp2(-0.3))])
        let main = HighlightMeasurer.Exposure(pixels: SimulatedFrames.rgba(daylight.main), stops: 0, clipLevel: clip)
        let first = HighlightMeasurer.calibratedStops(
            lighter: main, darker: SimulatedFrames.rgba(daylight.darkFrames[0]), darkerClipLevel: clip, nominalStops: 5)
        let night = SimulatedFrames(
            HighlightTruthScenes.nightLamps(), darkFrames: [.init(nominalStops: 5), .init(nominalStops: 10, exposureError: exp2(0.3))])
        let lighter = HighlightMeasurer.Exposure(pixels: SimulatedFrames.rgba(night.darkFrames[0]), stops: 5, clipLevel: clip)
        let second = HighlightMeasurer.calibratedStops(
            lighter: lighter, darker: SimulatedFrames.rgba(night.darkFrames[1]), darkerClipLevel: clip, nominalStops: 10)
        print(
            String(
                format: "Calibration: daylight frame true 5.300 -> %.4f (%d px); night second frame true 9.700 -> %.4f (%d px)",
                first.stops, first.pixels, second.stops, second.pixels))
        #expect(abs(first.stops - 5.3) < 0.02)
        #expect(abs(second.stops - 9.7) < 0.02)
        #expect(first.pixels >= HighlightMeasurer.minimumCalibrationPixels && second.pixels >= HighlightMeasurer.minimumCalibrationPixels)
    }

    @Test func calibrationKeepsTheNominalStopsWithoutEnoughPixels() {
        let scene = HighlightTruthScenes.nightLamps()
        let frames = SimulatedFrames(scene, darkFrames: [.init(nominalStops: 5, exposureError: exp2(-0.3))])
        let clip = HighlightTruthScenes.clipLevel
        let main = HighlightMeasurer.Exposure(pixels: SimulatedFrames.rgba(frames.main), stops: 0, clipLevel: clip)
        let result = HighlightMeasurer.calibratedStops(
            lighter: main, darker: SimulatedFrames.rgba(frames.darkFrames[0]), darkerClipLevel: clip, nominalStops: 5)
        #expect(result.stops == 5 && result.pixels < HighlightMeasurer.minimumCalibrationPixels)
    }

    /// nightLamps at 1024 px with a dark frame 5 stops under, its content moved 7 px right and 4 px up: the shift that
    /// registers it back is (−7, −4) in Core Image's coordinates (y up), within 1 px.
    @Test func registrationRecoversAKnownShift() throws {
        let scene = HighlightTruthScenes.nightLamps().upsampled(by: 2)
        let frames = SimulatedFrames(scene, darkFrames: [.init(nominalStops: 5)], shift: (dx: 7, dy: -4))
        let measurer = HighlightMeasurer(kernels: EmulsionTestCase.kernels)
        let shift = try #require(
            try measurer.registrationShift(
                of: frames.darkMeasurementFrames[0].image, gain: 32, to: frames.mainFrame.image, clipLevel: HighlightTruthScenes.clipLevel))
        print(String(format: "Registration: known (-7, -4) px, found (%.2f, %.2f)", shift.dx, shift.dy))
        #expect(abs(shift.dx + 7) <= 1 && abs(shift.dy + 4) <= 1)
    }

    /// adjacentLamps with dark frames {5, 10}, nothing moved: in the 10-stop frame only the two small lamps rise above
    /// the read noise (× 1024 in the registration rendition), and Vision moved that frame 204 px, so the +10 lamp read
    /// the night ground and took 5.6× the clip instead of 90.5×. Each frame stays within 1 px and the lamp within
    /// 0.05 stops of the truth.
    @Test func noiseDominatedFramesKeepTheirRegistration() throws {
        let frames = SimulatedFrames(HighlightTruthScenes.adjacentLamps(), darkFrames: [.init(nominalStops: 5), .init(nominalStops: 10)])
        let result = try frames.measure(.measuredBest)
        let truth = try frames.truthMap()
        let measured = result.map.cell(atPixelX: 261, y: 192).light.max()
        let expected = truth.cell(atPixelX: 261, y: 192).light.max()
        let shifts = result.darkFrames.map { String(format: "(%.2f, %.2f)", $0.registrationShiftX, $0.registrationShiftY) }
        print("Registration, adjacentLamps: shifts \(shifts.joined(separator: ", ")); +10 lamp \(measured) against truth \(expected)")
        for frame in result.darkFrames { #expect(hypot(frame.registrationShiftX, frame.registrationShiftY) <= 1) }
        #expect(abs(log2(measured / expected)) < 0.05)
    }

    @Test func mergePicksTheLeastDarkUnsaturatedFrame() {
        let clip = 2.0
        // Pixels: unsaturated in both; saturated in the first only; saturated in both.
        let first: [Float] = [0.5, 0.4, 0.3, 1, 1.99, 0.2, 0.2, 1, 2, 2, 2, 1]
        let second: [Float] = [0.016, 0.012, 0.01, 1, 0.06, 0.006, 0.006, 1, 1.98, 1, 1, 1]
        let merged = HighlightMeasurer.merged([
            .init(pixels: first, stops: 5, clipLevel: clip), .init(pixels: second, stops: 10, clipLevel: clip),
        ])
        let expected: [[Float]] = [[0.5 * 32, 0.4 * 32, 0.3 * 32], [0.06 * 1024, 0.006 * 1024, 0.006 * 1024], [1.98 * 1024, 1024, 1024]]
        for (pixel, light) in expected.enumerated() { #expect(Array(merged.trueLight[pixel * 4..<pixel * 4 + 3]) == light) }
        let flags: [Float] = merged.saturated.enumerated().filter { $0.offset % 4 < 3 }.map(\.element)
        #expect(flags == [0, 0, 0, 0, 0, 0, 1, 1, 1])
        let single = HighlightMeasurer.merged([.init(pixels: first, stops: 5, clipLevel: clip)])
        #expect(single.saturated[4] == 1 && single.trueLight[4] == 1.99 * 32)
    }

    /// nightTraffic with dark frames {5, 10}: the headlights moved 12 px and the tail lights moved 25 px are found by the
    /// local search, the headlights moved 60 px (past the window; +9, +11 and +7) and the vanished light are not.
    @Test func localSearchFindsNearMoversOnly() throws {
        let frames = SimulatedFrames(HighlightTruthScenes.nightTraffic(), darkFrames: [.init(nominalStops: 5), .init(nominalStops: 10)])
        let result = try frames.measure(.noBoost)
        var lines = ["Local search, nightTraffic {5,10}, noBoost: region: stops over the clip level at each light's centre"]
        let centres: [(String, [(Int, Int)], Bool)] = [
            ("headlights moved 12px", [(150, 300), (190, 300)], true), ("tail lights moved 25px", [(300, 345), (360, 345)], true),
            ("headlights moved 60px", [(230, 250), (350, 250)], false), ("vanished", [(490, 60)], false),
            ("headlights +11 moved 60px", [(150, 40), (270, 40)], false), ("headlights +7 moved 60px", [(250, 290), (370, 290)], false),
            ("lamp r8 +10 (fixed)", [(260, 130)], true),
        ]
        for (name, points, isFound) in centres {
            let stops = points.map { HighlightEnergyMap.stopsOverClip(result.map.cell(atPixelX: $0.0, y: $0.1).light) }
            lines.append("  \(name): " + stops.map { String(format: "%.2f", $0) }.joined(separator: ", "))
            for value in stops { #expect(isFound ? value > 3 : value == 0, "\(name): \(value)") }
        }
        // Every 60 px mover is about 50 px edge to edge from the nearest light seen only in the dark frames, past the
        // window (1.5 mm, 21 px here): no clipped pixel of its region may take a match, not only its centre. (Cells where
        // only the dark frames saw the moved light hold it, but nothing clipped there takes it.)
        let scene = frames.scene
        for region in scene.regions where region.name.contains("moved 60px") || region.name.hasPrefix("vanished") {
            let clipped = region.y.flatMap { y in region.x.map { (x: $0, y: y) } }.filter {
                Double(scene.truth[$0.y * scene.width + $0.x].max()) > HighlightTruthScenes.clipLevel
            }
            let worst = clipped.map { HighlightEnergyMap.stopsOverClip(result.map.cell(atPixelX: $0.x, y: $0.y).light) }.max() ?? 0
            #expect(!clipped.isEmpty && worst == 0, "\(region.name): \(worst) stops")
        }
        let s = result.shares
        lines.append(
            String(
                format: "  shares measured %.3f matched %.3f lower bound %.3f unmatched %.3f", s.measured, s.matched, s.lowerBound,
                s.unmatched))
        print(lines.joined(separator: "\n"))
        #expect(s.matched > 0 && s.unmatched > 0)
    }

    /// The capped estimate's ceiling survives the file (to its 1/4096-stop quantum) and a map without one writes no
    /// ceiling plane.
    @Test func lowerBoundCeilingRoundTripsThroughTheFile() throws {
        let frames = SimulatedFrames(HighlightTruthScenes.nightTraffic(), darkFrames: [.init(nominalStops: 5), .init(nominalStops: 10)])
        let capped = try frames.measure(.cappedEstimate).map
        let ceiling = try #require(capped.lowerBoundCeilingStops)
        #expect(ceiling.contains { $0 < Float(HighlightEnergyMap.maxStops) })
        let decoded = try HighlightEnergyMap(encoded: capped.encoded())
        let worst = zip(try #require(decoded.lowerBoundCeilingStops), ceiling).map { abs($0 - $1) }.max() ?? .infinity
        #expect(worst <= 0.5 / 4096 + 1e-6 && decoded.hasLowerBounds)
        let plain = try frames.measure(.estimate).map
        let decodedPlain = try HighlightEnergyMap(encoded: plain.encoded())
        #expect(plain.lowerBoundCeilingStops == nil && decodedPlain.lowerBoundCeilingStops == nil)
    }

    /// A ceiling of 0 stops caps the estimate at the plain source, so the flagged lights render as with no boost.
    @Test func aZeroCeilingRendersAsNoBoost() throws {
        let frames = SimulatedFrames(HighlightTruthScenes.nightTraffic(), darkFrames: [.init(nominalStops: 5), .init(nominalStops: 10)])
        let capped = try frames.measure(.cappedEstimate).map
        let zero = HighlightEnergyMap(
            width: capped.width, height: capped.height, imageWidth: capped.imageWidth, imageHeight: capped.imageHeight,
            values: capped.values, source: capped.source, ceilingStops: capped.ceilingStops, clippedShare: capped.clippedShare,
            lowerBoundShare: capped.lowerBoundShare, unmatchedShare: capped.unmatchedShare,
            lowerBoundCeilingStops: [Float](repeating: 0, count: capped.width * capped.height))
        var a = CuratedLooks.nightGlow
        a.grain = 0
        let renderer = EmulsionTestCase.sharedRenderer
        let withZero = EmulsionTestCase.codes(try renderer.render(frames.negative.withHighlightEnergy(zero), a))
        let noBoost = EmulsionTestCase.codes(try renderer.render(frames.negative.withHighlightEnergy(try frames.measure(.noBoost).map), a))
        let worst = zip(withZero, noBoost).map { simd_reduce_max(simd_abs($0 - $1)) }.max() ?? .infinity
        #expect(worst < 1e-3, "worst \(worst) codes")
    }
}

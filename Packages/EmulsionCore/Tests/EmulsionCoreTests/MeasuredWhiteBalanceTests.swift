import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// A map measured as shot, carried to another white balance by the fitted `WhiteBalanceTransform` (MOV-158), against a
/// map measured at that white balance and the truth (the scene 8 stops darker, unclipped, developed there and scaled
/// back), per lamp, on synthetic DNGs (a linear main frame, Bayer dark frames 5 and 10 stops under).
@Suite(.serialized)
struct MeasuredWhiteBalanceTests {
    private static var developer: Developer { EmulsionTestCase.sharedRenderer.developer }
    static let balances: [(name: String, whiteBalance: CameraWhiteBalance?)] = [
        ("as shot", nil), ("5000 K", CameraWhiteBalance(temperature: 5000, tint: 0)),
        ("3200 K tint 10", CameraWhiteBalance(temperature: 3200, tint: 10)),
    ]
    /// The as-shot map's added light per lamp, carried, within this share of the map measured at the render's balance.
    static let acceptance = 0.05
    private static let truthStops = 8.0
    private static let boxMargin = 4

    /// One lamp at one balance: added light summed over its box (all channels).
    struct Lamp {
        let name: String
        /// The as-shot map carried by the chosen form, the cone diagonal and the free 3×3.
        let carried: Double
        let carriedCone: Double
        let carriedFree: Double
        /// The map measured at this balance (identity transform).
        let there: Double
        /// max(T′ − S′, 0) per channel where the develop clipped: the light the map is built to add. A channel whose
        /// true light is under the light developed now (Apple's rebuilt clipped level, or a saturated colour negative in
        /// the working space: the green lamp's red at 3200 K, −2.9× the clip at its centre) is neither added nor removed,
        /// so it counts 0 here; the signed sum put the green lamp at +35% (+8.5% against this).
        let truth: Double
        /// T′ − S′ summed with its sign, for the table.
        let signedTruth: Double
        /// Where the scene's true light is under the clip (a soft lamp's edge): added by the carried map, and where
        /// nothing clipped in this develop (must be 0).
        let underClip: Double
        let unclipped: Double

        var error: Double { carried / there - 1 }
    }

    struct Balance {
        let name: String
        let transform: WhiteBalanceTransform
        let cat16Residual: Double
        let lamps: [Lamp]
    }

    /// The table for `scene` at `balances`.
    static func table(
        _ scene: HighlightTruthScenes.Scene, balances: [(name: String, whiteBalance: CameraWhiteBalance?)] = balances,
        darkFrameMosaic: SyntheticDNG.Mosaic = .bayerRGGB
    ) throws -> [Balance] {
        let main = HighlightMeasurementFileTests.dng(scene, .linearRGB, stops: 0)
        let darkFrames = [5.0, 10].map {
            DarkFrame(data: HighlightMeasurementFileTests.dng(scene, darkFrameMosaic, stops: $0), exposureStops: $0)
        }
        let unclipped = HighlightMeasurementFileTests.dng(scene, .linearRGB, stops: truthStops)
        let asShotMeasurement = try #require(try developer.measureHighlights(main: main, darkFrames: darkFrames))
        let asShotMap = asShotMeasurement.map
        // The fixture is about the white balance: its dark frames must register where they were taken.
        for frame in asShotMeasurement.report.darkFrames {
            #expect(frame.isRegistered && hypot(frame.registrationShiftX, frame.registrationShiftY) < 1, "\(scene.name): \(frame)")
        }
        let decoder = try #require(try developer.rawDecoder(main, maxDimension: HighlightMeasurer.measurementLongEdge))
        let anchor = decoder.exposureAnchorStops
        let truthDecoder = try #require(
            try developer.rawDecoder(unclipped, maxDimension: HighlightMeasurer.measurementLongEdge, exposureAnchorStops: anchor))
        let sampleDecoder = try #require(
            try developer.rawDecoder(main, maxDimension: WhiteBalanceSample.longEdge, exposureAnchorStops: anchor))
        let asShotSample = try sampleDecoder.whiteBalanceSample(nil)
        let renderer = EmulsionTestCase.sharedRenderer
        let width = scene.width
        let lampClip = Float(HighlightTruthScenes.clipLevel)
        var results = [Balance]()
        for (name, balance) in balances {
            let negative = try decoder.negative(whiteBalance: balance)
            let clip = try #require(negative.clipLevel)
            let plain = try Kernels.floats(negative.image)
            let truth = try Kernels.floats(truthDecoder.negative(whiteBalance: balance).image).map { $0 * Float(exp2(truthStops)) }
            let clipped = try Kernels.floats(renderer.kernels.clippedLight(of: negative.image, clipLevel: clip))
            let current = try sampleDecoder.whiteBalanceSample(balance)
            let transform = try WhiteBalanceTransform(from: asShotSample, to: current)
            let pairs = WhiteBalanceSample.usablePairs(asShotSample, current)
            let cat16Residual =
                balance == nil
                ? 0 : WhiteBalanceTransform(fittedTo: pairs, cone: WhiteBalanceTransform.cat16ConeFromWorking).coneDiagonalResidual
            let coneMatrix =
                balance == nil
                ? matrix_identity_double3x3 : WhiteBalanceTransform.coneDiagonal(pairs, cone: WhiteBalanceTransform.coneFromWorking)
            let freeMatrix = balance == nil ? matrix_identity_double3x3 : (WhiteBalanceTransform.free(pairs) ?? coneMatrix)
            let mapThere =
                balance == nil
                ? asShotMap
                : try #require(
                    try developer.measureHighlights(main: main, darkFrames: darkFrames, unmatched: .measuredBest, whiteBalance: balance)
                ).map
            func added(_ map: HighlightEnergyMap, _ matrix: simd_double3x3) throws -> [Float] {
                let carried = WhiteBalanceTransform(
                    matrix: matrix, form: .free, residual: 0, coneDiagonalResidual: 0, freeResidual: 0, conditioning: 0, sampleCount: 0)
                let exposed = try Kernels.floats(
                    renderer.exposedScene(negative.withHighlightEnergy(map, whiteBalanceTransform: carried), Adjustments()))
                return zip(exposed, plain).map { $0 - $1 }
            }
            let (carried, carriedCone, carriedFree, there) = (
                try added(asShotMap, transform.matrix), try added(asShotMap, coneMatrix), try added(asShotMap, freeMatrix),
                try added(mapThere, matrix_identity_double3x3)
            )
            func sum(_ values: [Float], _ i: Int) -> Double { Double(values[i * 4] + values[i * 4 + 1] + values[i * 4 + 2]) }
            func added(_ truth: [Float], _ plain: [Float], _ i: Int) -> Double {
                var total = 0.0
                for c in 0..<3 { total += Double(max(truth[i * 4 + c] - plain[i * 4 + c], 0)) }
                return total
            }
            var lamps = [Lamp]()
            for region in scene.regions {
                var totals = [Double](repeating: 0, count: 8)
                for y in max(region.y.lowerBound - boxMargin, 0)..<min(region.y.upperBound + boxMargin, scene.height) {
                    for x in max(region.x.lowerBound - boxMargin, 0)..<min(region.x.upperBound + boxMargin, width) {
                        let i = y * width + x
                        totals[0] += sum(carried, i)
                        totals[1] += sum(carriedCone, i)
                        totals[2] += sum(carriedFree, i)
                        totals[3] += sum(there, i)
                        let developClipped = max(clipped[i * 4], clipped[i * 4 + 1], clipped[i * 4 + 2]) > 0
                        if developClipped {
                            totals[4] += added(truth, plain, i)
                            totals[7] += sum(truth, i) - sum(plain, i)
                        }
                        if scene.truth[i].max() <= lampClip { totals[5] += sum(carried, i) }
                        if !developClipped { totals[6] += sum(carried, i) }
                    }
                }
                lamps.append(
                    Lamp(
                        name: region.name, carried: totals[0], carriedCone: totals[1], carriedFree: totals[2], there: totals[3],
                        truth: totals[4], signedTruth: totals[7], underClip: totals[5], unclipped: totals[6]))
            }
            results.append(Balance(name: name, transform: transform, cat16Residual: cat16Residual, lamps: lamps))
        }
        print(report(scene.name, results))
        return results
    }

    static func report(_ name: String, _ results: [Balance]) -> String {
        func percent(_ a: Double, _ b: Double) -> String { String(format: "%+.1f%%", (a / b - 1) * 100) }
        var lines = ["MOV-158 white balance, \(name): per lamp, carried as-shot map (chosen | cone | free) vs map there vs truth"]
        for balance in results {
            let t = balance.transform
            lines.append(
                String(
                    format: "  %@: form %@, residual %.4f (cone Bradford %.4f, CAT16 %.4f, free %.4f), conditioning %.2e, %d samples",
                    balance.name, t.form.rawValue, t.residual, t.coneDiagonalResidual, balance.cat16Residual, t.freeResidual,
                    t.conditioning, t.sampleCount))
            for lamp in balance.lamps {
                lines.append(
                    String(
                        format:
                            "    %@: carried %.1f (%@ vs there; cone %@, free %@) | there %.1f | truth %.1f (carried %@, there %@; signed %.1f)"
                            + " | under the clip %.2f, unclipped %.2f",
                        lamp.name, lamp.carried, percent(lamp.carried, lamp.there), percent(lamp.carriedCone, lamp.there),
                        percent(lamp.carriedFree, lamp.there), lamp.there, lamp.truth, percent(lamp.carried, lamp.truth),
                        percent(lamp.there, lamp.truth), lamp.signedTruth, lamp.underClip, lamp.unclipped))
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The colour chart: enough colour for the free 3×3, which then carries every lamp within the acceptance.
    @Test func aColorChartCarriesItsLampsFreely() throws {
        let results = try Self.table(HighlightTruthScenes.colorChartLamps())
        for balance in results.dropFirst() {
            #expect(balance.transform.form == .free, "\(balance.name): \(balance.transform.conditioning)")
            for lamp in balance.lamps {
                #expect(abs(lamp.error) <= Self.acceptance, "\(balance.name) \(lamp.name): \(lamp.error)")
                #expect(lamp.unclipped == 0)
            }
        }
    }

    /// With linear (not Bayer) dark frames every lamp of the chart, the saturated green included, adds its true light
    /// within 0.1% at every balance (measured ≤ 0.03%): the map, tent, calibration and carrying are exact here, and the
    /// Bayer table's −4% to +8.5% per lamp on this chart (−16% to +10.5% on nightLamps' r3 lamp and tube) is the dark
    /// frames' demosaicing of small, saturated lights.
    @Test func linearDarkFramesAddTheTrueLight() throws {
        let results = try Self.table(HighlightTruthScenes.colorChartLamps(), darkFrameMosaic: .linearRGB)
        for balance in results {
            for lamp in balance.lamps {
                #expect(abs(lamp.carried / lamp.truth - 1) <= Self.linearDarkFrameTolerance, "\(balance.name) \(lamp.name)")
            }
        }
    }

    /// Soft lamps: carried within the acceptance, nothing added where nothing clipped.
    @Test func softLampsAreCarriedAndAddNothingWhereNothingClipped() throws {
        let results = try Self.table(HighlightTruthScenes.softLamps())
        for balance in results.dropFirst() {
            for lamp in balance.lamps {
                #expect(abs(lamp.error) <= Self.acceptance, "\(balance.name) \(lamp.name): \(lamp.error)")
            }
        }
        #expect(results.allSatisfy { $0.lamps.allSatisfy { $0.unclipped == 0 } })
    }

    /// An editor-sized preview (1024 px, a draft decode with the full-size develop's clipped light, as the editor makes
    /// it) against the full-size render of a 2048 px DNG (nightLamps × 4), as shot and at 3200 K tint 10, both with the
    /// map carried by the same transform: the light the map adds (times each pixel's area), asserted, and per light Night
    /// Glow's rim (the red the render adds over the same at halation 0, Display P3 codes; the export averaged 2 × 2 to
    /// the preview's grid) as `MeasuredPreviewRimProbe` profiles it: peak, integral over 0–0.5 mm and half-width, printed.
    /// Lamps were within 0.8% (peak) and 1.2% (integral) at both balances; the 16 px tube's peak 8.3% under as shot,
    /// which local tone makes (the film kernels' rim is within 0.1%: the probe's stages).
    /// Also at thumbnail scale, a 256 px preview of the 512 px scene: the added light still agrees exactly, but a preview
    /// pixel there is 0.14 mm, twice the rim's half-width, so the rim figures compare sampling, not the rim (measured:
    /// the preview's rim 1% weaker to 47% stronger than the averaged export, half-widths one pixel).
    /// The 1024 px case (a 2048 px frame) runs only with `EMULSION_MOV158_PROOF`.
    @Test(
        arguments: TestEnvironment.highlightProof.isSet
            ? [(upsampling: 4, previewEdge: 1024), (upsampling: 1, previewEdge: 256)] : [(upsampling: 1, previewEdge: 256)])
    func editorPreviewAddsTheExportsLight(upsampling: Int, previewEdge: Int) throws {
        let scene = upsampling > 1 ? HighlightTruthScenes.nightLamps().upsampled(by: upsampling) : HighlightTruthScenes.nightLamps()
        let edge = CGFloat(previewEdge)
        let main = HighlightMeasurementFileTests.dng(scene, .linearRGB, stops: 0)
        let darkFrames = [5.0, 10].map {
            DarkFrame(data: HighlightMeasurementFileTests.dng(scene, .bayerRGGB, stops: $0), exposureStops: $0)
        }
        let map = try #require(try Self.developer.measureHighlights(main: main, darkFrames: darkFrames)).map
        let renderer = EmulsionTestCase.sharedRenderer
        let fullDecoder = try #require(try Self.developer.rawDecoder(main))
        let anchor = fullDecoder.exposureAnchorStops
        let previewDecoder = try #require(try Self.developer.rawDecoder(main, maxDimension: edge, exposureAnchorStops: anchor))
        let sampleDecoder = try #require(
            try Self.developer.rawDecoder(main, maxDimension: WhiteBalanceSample.longEdge, exposureAnchorStops: anchor))
        let asShotSample = try sampleDecoder.whiteBalanceSample(nil)
        var look = CuratedLooks.nightGlow
        look.grain = 0
        var plainLook = look
        plainLook.halation = 0
        var lines = ["MOV-158 preview (\(previewEdge) px) vs full size (\(scene.width) px), nightLamps, measured map, Night Glow"]
        for (name, balance) in [Self.balances[0], Self.balances[2]] {
            let transform = try WhiteBalanceTransform(from: asShotSample, to: try sampleDecoder.whiteBalanceSample(balance))
            let developed = try fullDecoder.negative(whiteBalance: balance)
            let light = try #require(try renderer.measureClippedLight(of: developed))
            let full = developed.withHighlightEnergy(map, whiteBalanceTransform: transform)
            let preview = try renderer.preview(
                try previewDecoder.negative(whiteBalance: balance), longestEdge: edge, clippedLight: light
            ).withHighlightEnergy(map, whiteBalanceTransform: transform)
            func added(_ negative: Negative) throws -> SIMD3<Double> {
                let area = pow(Double(scene.width) / negative.size.width, 2)
                let exposed = MeasuredPreviewConservationTests.sum(try Kernels.floats(renderer.exposedScene(negative, look)))
                return (exposed - MeasuredPreviewConservationTests.sum(try Kernels.floats(negative.image))) * area
            }
            func rimRed(_ negative: Negative) throws -> [Double] {
                let width = Int(negative.size.width)
                let with = EmulsionTestCase.codes(try renderer.render(negative, look))
                let without = EmulsionTestCase.codes(try renderer.render(negative, plainLook))
                let red = zip(with, without).map { SIMD3(repeating: $0.x - $1.x) }
                return MeasuredPreviewRimProbe.topRowFirst(red, width: width).map(\.x)
            }
            let (previewAdded, fullAdded) = (try added(preview), try added(full))
            let addedError = (previewAdded - fullAdded) / fullAdded
            lines.append(
                String(
                    format: "  %@ (%@): added light full %.4g preview %+.2f%% %+.2f%% %+.2f%%", name, transform.form.rawValue,
                    fullAdded.sum(), 100 * addedError.x, 100 * addedError.y, 100 * addedError.z))
            #expect(simd_reduce_max(simd_abs(addedError)) < Self.editorAddedTolerance, "\(name): \(addedError)")
            let previewRim = try rimRed(preview)
            let fullRim = MeasuredPreviewRimProbe.averaged(try rimRed(full), width: scene.width, height: scene.height)
            for region in scene.regions {
                let p = MeasuredPreviewRimProbe.profile(previewRim, width: scene.width / 2, scale: 2, region: region, scene: scene)
                let f = MeasuredPreviewRimProbe.profile(fullRim, width: scene.width / 2, scale: 2, region: region, scene: scene)
                lines.append("    rim codes, \(region.name): " + MeasuredPreviewRimProbe.compare(p, f))
            }
        }
        print(lines.joined(separator: "\n"))
    }

    /// Added light against the truth with linear dark frames, per lamp.
    private static let linearDarkFrameTolerance = 0.001
    /// The editor preview's added light within this share of the full size's per channel (a draft decode, not a resize
    /// of the full develop, so not the conservation tests' 0.01%).
    private static let editorAddedTolerance = 0.02
}

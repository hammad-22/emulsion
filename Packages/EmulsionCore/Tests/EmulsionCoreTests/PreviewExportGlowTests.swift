import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// The editor preview's clipped-highlight glow against the export's at the as-shot and other white balances (MOV-190),
/// on a synthetic DNG: five clipped lamps on mid-gray, which 3000 K's blue gain puts on the lit surround's slope.
@Suite(.serialized)
struct PreviewExportGlowTests {
    private static let look: Adjustments = {
        var look = Adjustments.neutral
        (look.halation, look.backing, look.highlightEnergyStops) = (1, .unbacked, 4)
        return look
    }()
    /// The preview's added glow within this share of the export's, in layer exposure and in display red excess.
    private static let glowTolerance = 0.02
    private static let rimTolerance = 0.05

    @Test(arguments: [nil, 5000, 3000] as [Double?])
    func previewGlowMatchesTheExports(kelvin: Double?) throws {
        let (preview, export) = try Self.previewAndExport(kelvin: kelvin, lightKelvin: kelvin)

        let glow = (preview: try Self.addedGlow(preview), export: try Self.addedGlow(export))
        let rim = (preview: try Self.addedRedExcess(preview), export: try Self.addedRedExcess(export))
        let gaps = (glow: glow.preview / glow.export - 1, rim: rim.preview / rim.export - 1)
        print(
            String(
                format: "MOV-190 %@: glow preview %.1f export %.1f (%+.2f%%), red excess %.1f %.1f (%+.2f%%)",
                kelvin.map { "\(Int($0)) K" } ?? "as shot", glow.preview, glow.export, 100 * gaps.glow, rim.preview, rim.export,
                100 * gaps.rim))
        #expect(glow.export > 0 && abs(gaps.glow) < Self.glowTolerance, "glow \(glow)")
        #expect(rim.export > 0 && abs(gaps.rim) < Self.rimTolerance, "red excess \(rim)")
    }

    /// While the white balance control moves, the preview reads light held from the last one: its glow stays within a few
    /// times the export's (measured 0.5× and 2.1×; with the surround held too, 22× and 0.05×).
    @Test(arguments: [(nil, 3000), (3000, nil)] as [(Double?, Double?)])
    func lightHeldFromAnotherWhiteBalanceNeverFlashes(measuredAt lightKelvin: Double?, shownAt kelvin: Double?) throws {
        let (preview, export) = try Self.previewAndExport(kelvin: kelvin, lightKelvin: lightKelvin)
        let ratio = try Self.addedRedExcess(preview) / Self.addedRedExcess(export)
        print("MOV-190 held light: red excess \(ratio)× the export's")
        #expect(ratio > 1 / 3.0 && ratio < 3)
    }

    /// The scene's half-size editor preview at `kelvin` (as shot if nil), with the light measured at `lightKelvin`, and its export.
    private static func previewAndExport(kelvin: Double?, lightKelvin: Double?) throws -> (preview: Negative, export: Negative) {
        let scene = HighlightTruthScenes.colorChartLamps().upsampled(by: 2)
        let data = HighlightMeasurementFileTests.dng(scene, .linearRGB, stops: 0)
        func whiteBalance(_ kelvin: Double?) -> CameraWhiteBalance? { kelvin.map { CameraWhiteBalance(temperature: $0, tint: 0) } }
        let renderer = EmulsionTestCase.sharedRenderer
        let export = try renderer.developer.develop(data, whiteBalance: whiteBalance(kelvin))
        let measured =
            lightKelvin == kelvin ? export : try renderer.developer.develop(data, whiteBalance: whiteBalance(lightKelvin))
        let edge = CGFloat(scene.width / 2)
        let decoder = try #require(
            try renderer.developer.rawDecoder(data, maxDimension: edge, exposureAnchorStops: export.exposureAnchorStops))
        let preview = try renderer.preview(
            decoder.negative(whiteBalance: whiteBalance(kelvin)), longestEdge: edge,
            clippedLight: renderer.measureClippedLight(of: measured), atItsWhiteBalance: lightKelvin == kelvin)
        return (preview, export)
    }

    /// The red layer exposure the estimate adds to the glow, its mean over the frame × 1000.
    private static func addedGlow(_ negative: Negative) throws -> Double {
        let clipLevel = try #require(negative.clipLevel)
        func mean(stops: Double) throws -> Double {
            let glow = try HighlightEnergyTests.estimatedGlow(
                negative.image, stops: stops, clip: clipLevel, highlights: negative.clippedHighlights, saturation: look.printSaturation)
            return EmulsionTestCase.mean(Fixtures.linear(glow).map(\.x))
        }
        return try (mean(stops: look.highlightEnergyStops) - mean(stops: 0)) * 1000
    }

    /// The red excess the estimate adds to the render, mean display codes × 1000, before any JPEG coding.
    private static func addedRedExcess(_ negative: Negative) throws -> Double {
        var plain = look
        plain.highlightEnergyStops = 0
        func mean(_ look: Adjustments) throws -> Double {
            EmulsionTestCase.mean(
                EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(negative, look)).map(HalationRim.redExcess))
        }
        return try (mean(look) - mean(plain)) * 1000
    }
}

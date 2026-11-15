import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Past diffuse white, highlight chroma retention turns its target to the neutral print's white and its weight to 1
/// (MOV-99), so very bright light reaches white and never darkens as it brightens; nothing up to +6 stops changes.
struct RetentionFadeTests {
    static let amount = FilmLook.tungstenStock.highlightChromaRetention

    @Test func nothingChangesUpToTheWhiteBand() {
        for stops in stride(from: -4.0, through: FilmModel.retentionWhiteStops.lowerBound, by: 0.01) {
            #expect(FilmModel.retentionWhiteShare(stops: stops) == 0)
            #expect(FilmModel.retentionWeight(amount: Self.amount, stops: stops) == Self.amount * FilmModel.smoothstep(1.5, 4.0, stops))
        }
        for stops in stride(from: FilmModel.retentionWhiteStops.upperBound, through: 14, by: 0.25) {
            #expect(FilmModel.retentionWhiteShare(stops: stops) == 1 && FilmModel.retentionWeight(amount: Self.amount, stops: stops) == 1)
        }
    }

    /// Tinted light from +4 to +12 stops, across the white band: the kernel follows the mirror (as `FilmModelTests`, 0.6 codes).
    @Test func kernelMatchesItsMirrorThroughTheFade() throws {
        let tints: [SIMD3<Float>] = [[1.0, 0.8, 0.7], [0.7, 1.0, 0.8], [0.75, 0.8, 1.0], [1.0, 0.85, 0.6]]
        let colors = stride(from: 4.0, through: 12.0, by: 0.5).flatMap { stops in tints.map { $0 * Float(0.18 * pow(2, stops)) } }
        let gpu = EmulsionTestCase.codes(try EmulsionTestCase.render(Fixtures.row(colors, space: SceneFixtures.linearP3)))
        for (i, c) in colors.enumerated() {
            let ref = FilmLook.stock.render(SIMD3(Double(c.x), Double(c.y), Double(c.z)))
            for k in 0..<3 {
                let refCode = Double(Fixtures.encode(Float(min(1, ref[k])))) * 255
                #expect(abs(gpu[i][k] - refCode) < 0.6, "color \(i) channel \(k): \(gpu[i][k]) vs \(refCode)")
            }
        }
    }

    /// Saturated light, linear P3: the pure primaries and an orange.
    static let saturated: [(name: String, light: SIMD3<Float>)] = [
        ("red", [1, 0, 0]), ("green", [0, 1, 0]), ("blue", [0, 0, 1]), ("orange", [1, 0.45, 0.1]),
    ]
    static let rampStops = 0.0...12.0
    static let rampSamples = 1024

    /// The ramp printed through Tungsten 800 without its texture (grain and halation are spatial), as display-encoded P3.
    static func ramp(_ light: SIMD3<Float>) throws -> [SIMD3<Double>] {
        let span = rampStops.upperBound - rampStops.lowerBound
        let row = (0..<rampSamples).map { i in
            let stops = rampStops.lowerBound + span * Double(i) / Double(rampSamples - 1)
            return light * Float(0.18 * pow(2, stops))
        }
        var look = CuratedLooks.tungsten800
        (look.grain, look.halation) = (0, 0)
        return RegressionImage(rendering: try EmulsionTestCase.render(Fixtures.row(row, space: SceneFixtures.linearP3), look)).encoded
    }

    /// Brighter light never prints darker (per 1/85-stop step), and no step bands.
    static let largestLightnessDropPerStep = 0.05

    @Test(arguments: saturated.map(\.name))
    func saturatedRampsRiseMonotonicallyWithoutBands(_ name: String) throws {
        let light = try #require(Self.saturated.first { $0.name == name }).light
        let lab = try Self.ramp(light).map(ColorDifference.lab(fromDisplayP3:))
        let samples = try Self.ramp(light)
        #expect(Banding.bands(in: samples).isEmpty, "\(name): \(Banding.bands(in: samples))")
        let worst = zip(lab, lab.dropFirst()).map { $1.x - $0.x }.min() ?? 0
        #expect(worst > -Self.largestLightnessDropPerStep, "\(name): lightness falls by \(worst) in one step")
    }

    /// Every ramp, pure primaries included, ends at the print's white at +12 stops (measured: L* 99.2, C* 8.5,
    /// Tungsten 800's scan toning warming it).
    @Test(arguments: saturated.map(\.name))
    func saturatedLightEndsNearWhite(_ name: String) throws {
        let light = try #require(Self.saturated.first { $0.name == name }).light
        let top = ColorDifference.lab(fromDisplayP3: try Self.ramp(light).last ?? .zero)
        print(String(format: "%@ ramp at +12 stops: L* %.1f a* %+.1f b* %+.1f C* %.1f", name, top.x, top.y, top.z, hypot(top.y, top.z)))
        #expect(top.x > 95 && hypot(top.y, top.z) < 10, "\(name) at +12 stops: \(top)")
    }
}

/// Writes the saturated ramps as strips (`retention-ramps.png`, red, green, blue, orange from top, +0…+12 stops left to
/// right) when `EMULSION_PROOF_DIR` is set.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_PROOF_DIR"] != nil))
struct RetentionFadeProof {
    static let stripHeight = 64

    @Test func writesTheRamps() throws {
        let folder = try #require(ProcessInfo.processInfo.environment["EMULSION_PROOF_DIR"])
        var look = CuratedLooks.tungsten800
        (look.grain, look.halation) = (0, 0)
        let width = RetentionFadeTests.rampSamples
        let lights = RetentionFadeTests.saturated.map(\.light)
        let span = RetentionFadeTests.rampStops.upperBound - RetentionFadeTests.rampStops.lowerBound
        // Fixture rows run bottom first, so the first light is the top strip.
        let scene = Fixtures.image(width: width, height: lights.count * Self.stripHeight, space: SceneFixtures.linearP3) { x, y in
            let stops = RetentionFadeTests.rampStops.lowerBound + span * Double(x) / Double(width - 1)
            return lights[lights.count - 1 - y / Self.stripHeight] * Float(0.18 * pow(2, stops))
        }
        try EmulsionTestCase.writePNG(
            EmulsionTestCase.render(scene, look), to: URL(fileURLWithPath: folder).appending(path: "retention-ramps.png"))
    }
}

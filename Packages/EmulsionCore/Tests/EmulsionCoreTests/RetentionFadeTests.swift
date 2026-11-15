import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Highlight chroma retention fades out far past diffuse white (MOV-99), so light that bright prints through the
/// layers' own response; nothing below the fade changes.
struct RetentionFadeTests {
    @Test func weightIsUnchangedUpToTheFadeAndZeroPastIt() {
        for stops in stride(from: -4.0, through: FilmModel.retentionFadeStops.lowerBound, by: 0.01) {
            #expect(FilmModel.retentionWeight(stops: stops) == FilmModel.smoothstep(1.5, 4.0, stops), "\(stops) stops")
        }
        for stops in stride(from: FilmModel.retentionFadeStops.upperBound, through: 14, by: 0.25) {
            #expect(FilmModel.retentionWeight(stops: stops) == 0)
        }
        let mid = (FilmModel.retentionFadeStops.lowerBound + FilmModel.retentionFadeStops.upperBound) / 2
        #expect(abs(FilmModel.retentionWeight(stops: mid) - 0.5) < 1e-12)
    }

    /// Tinted light from +4 to +12 stops, across the fade: the kernel follows the mirror (as `FilmModelTests`, 0.6 codes).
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

    @Test(arguments: saturated.map(\.name))
    func saturatedRampsHaveNoBands(_ name: String) throws {
        let light = try #require(Self.saturated.first { $0.name == name }).light
        let samples = try Self.ramp(light)
        #expect(Banding.bands(in: samples).isEmpty, "\(name): \(Banding.bands(in: samples))")
        let top = ColorDifference.lab(fromDisplayP3: samples[samples.count - 1])
        print(String(format: "%@ ramp at +12 stops: L* %.1f a* %+.1f b* %+.1f C* %.1f", name, top.x, top.y, top.z, hypot(top.y, top.z)))
    }

    /// Light that exposes every layer reaches near-white at the top instead of being held at its own hue (measured on
    /// an M4 Max: L* 99.2, C* 8.7 at +12 stops; L* 88.0, C* 32.4 before MOV-99).
    @Test func orangeReachesNearWhiteAtTheTop() throws {
        let top = ColorDifference.lab(fromDisplayP3: try Self.ramp([1, 0.45, 0.1]).last ?? .zero)
        #expect(top.x > 95 && hypot(top.y, top.z) < 15, "orange at +12 stops: \(top)")
    }

    /// Without a spectral-overlap floor (deferred to MOV-23) pure P3 light never exposes the other layers, so it stays
    /// saturated however bright (measured at +12 stops: red C* 107, green 119, blue 112).
    @Test(arguments: ["red", "green", "blue"])
    func purePrimariesStayTintedWithoutTheFloor(_ name: String) throws {
        let light = try #require(Self.saturated.first { $0.name == name }).light
        let top = ColorDifference.lab(fromDisplayP3: try Self.ramp(light).last ?? .zero)
        #expect(hypot(top.y, top.z) > 80, "\(name) at +12 stops: \(top)")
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

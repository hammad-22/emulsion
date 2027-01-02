import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// What a measured map does to the rendered rim (MOV-158), and that photos without one render exactly as before.
@Suite(.serialized)
struct MeasuredHalationOutcomeTests {
    /// SHA-256 of `NightSceneRenders`' 8-bit renders at the base, stable across runs and processes. Last recorded for
    /// MOV-101, whose shorter print equation moved isolated pixels by one code. Record them again from the base whenever
    /// it changes the look.
    private static let baseHashes = [
        "default": "abee1c41419d74d0edabfe28ef32a0e55d61852c4ee5a4b2a85a73a802217cc4",
        "night-glow": "f5828b705bea28c7f2a8eeacd1796a448f9e73a3169922796a96a8b498fb7879",
        "tungsten-800": "1388234747b1497edd345703987178d8e6943d5d8b580e1ff97c46f5a84f6b20",
    ]

    @Test(arguments: NightSceneRenders.looks.map(\.name))
    func photosWithoutAMapRenderAsBefore(look: String) throws {
        let adjustments = try #require(NightSceneRenders.looks.first { $0.name == look }?.adjustments)
        let negative = NightSceneRenders.negative
        let never = try NightSceneRenders.bytes(negative, adjustments)
        // The recorded hashes are this Mac's GPU; CI's GPU moves isolated pixels (Tests/AGENTS.md), so CI checks only bytes below.
        if !VisualRegression.isCI {
            #expect(NightSceneRenders.sha256(never) == Self.baseHashes[look], "\(look): \(NightSceneRenders.sha256(never))")
        }
        let map = HighlightTruthScenes.nightLamps().capture(darkFrameStops: 6, addsNoise: false).map
        let removed = try NightSceneRenders.bytes(negative.withHighlightEnergy(map).withoutHighlightEnergy(), adjustments)
        #expect(removed == never)
    }

    private static let rimRadiusMillimetres = 0.5

    /// Red excess (halation on minus off, display codes) at most `rimRadiusMillimetres` outside each region's bright
    /// light (truth over half the clip), largest value; with the measured map from dark frames {5, 10} and with the look's
    /// estimate, for Night Glow and Tungsten 800 without grain. Not the glints: their whole surface is that bright.
    @Test(arguments: TestEnvironment.highlightScenes(HighlightTruthScenes.all().map(\.name).filter { $0 != "specularGlints" }))
    func rimsWithTheMeasuredMap(sceneName: String) throws {
        let scene = try #require(HighlightTruthScenes.all().first { $0.name == sceneName })
        let capture = scene.capture(darkFrames: [5, 10], addsNoise: true)
        let image = MeasuredHalationTests.image(capture.main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
        let estimated = Negative(image: image, contract: .sceneReferred, clipLevel: HighlightTruthScenes.clipLevel)
        let measured = estimated.withHighlightEnergy(capture.map)
        var lines = ["Rim (red excess, max codes within 0.5 mm) \(scene.name): look / region: measured | estimate | plain"]
        for (name, look) in [("Night Glow", CuratedLooks.nightGlow), ("Tungsten 800", CuratedLooks.tungsten800)] {
            var a = look
            a.grain = 0
            let rimsMeasured = try Self.rims(measured, a, scene: scene)
            let rimsEstimated = try Self.rims(estimated, a, scene: scene)
            var plain = a
            plain.highlightEnergyStops = 0
            let rimsPlain = try Self.rims(estimated, plain, scene: scene)
            for (i, region) in scene.regions.enumerated() {
                lines.append(
                    String(format: "  %@ / %@: %6.2f | %6.2f | %6.2f", name, region.name, rimsMeasured[i], rimsEstimated[i], rimsPlain[i]))
                Self.expectRim(region.name, measured: rimsMeasured[i], plain: rimsPlain[i], look: name)
            }
        }
        print(lines.joined(separator: "\n"))
    }

    /// Lamps and tubes get a clearly visible rim. Lit surfaces that clip nowhere (the wall, the crosswalk) get only the
    /// plain halation's fringe at the measured path's larger return: at most plain × measuredMaxReturn / maxReturn + 0.5
    /// codes (halation is linear in the return; docs/ENGINE.md "Measured clipped highlights"). Bulbs and the sky edge are
    /// reported only.
    private static func expectRim(_ region: String, measured: Double, plain: Double, look: String) {
        switch region {
        case let r where r.hasPrefix("wall"), let r where r.hasPrefix("crosswalk"):
            let scaled = plain * Halation.measuredMaxReturn / Halation.maxReturn
            #expect(measured <= scaled + 0.5, "\(look) \(region): \(measured) against \(scaled)")
        case let r where r.hasPrefix("lamp"), let r where r.hasPrefix("tube"): #expect(measured >= 10, "\(look) \(region): \(measured)")
        default: break
        }
    }

    /// The largest red excess in each region's ring.
    static func rims(_ negative: Negative, _ a: Adjustments, scene: HighlightTruthScenes.Scene) throws -> [Double] {
        var off = a
        off.halation = 0
        let renderer = EmulsionTestCase.sharedRenderer
        let on = EmulsionTestCase.codes(try renderer.render(negative, a))
        let without = EmulsionTestCase.codes(try renderer.render(negative, off))
        let reach = Int(rimRadiusMillimetres / Halation.millimetresPerPixel(longEdge: Double(max(scene.width, scene.height))))
        let bright = scene.truth.map { Double($0.max()) >= 0.5 * HighlightTruthScenes.clipLevel }
        return scene.regions.map { region in
            var largest = 0.0
            for y in max(region.y.lowerBound - reach, 0)..<min(region.y.upperBound + reach, scene.height) {
                for x in max(region.x.lowerBound - reach, 0)..<min(region.x.upperBound + reach, scene.width)
                where !bright[y * scene.width + x] {
                    let near = (-reach...reach).contains { j in
                        (-reach...reach).contains { i in
                            let (sx, sy) = (x + i, y + j)
                            return i * i + j * j <= reach * reach && region.contains(x: sx, y: sy) && bright[sy * scene.width + sx]
                        }
                    }
                    guard near else { continue }
                    let k = (scene.height - 1 - y) * scene.width + x
                    let excess = (on[k].x - (on[k].y + on[k].z) / 2) - (without[k].x - (without[k].y + without[k].z) / 2)
                    largest = max(largest, excess)
                }
            }
            return largest
        }
    }
}

import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// A measured map gives the film the clipped light's true energy (MOV-158): a lamp's core then saturates every layer
/// and prints as the stock prints white, with its red rim outside. Before (85abd0c, the map fed halation only) the core
/// kept its clipped exposure under a large red glow: Night Glow cores R − G 1.7–9.4 codes over the render without
/// halation's −0.3, Tungsten 800 10.2–15.0 over 9.1 (the estimate path: 18–43).
@Suite(.serialized)
struct MeasuredCoreTests {
    private static let clip = HighlightTruthScenes.clipLevel

    /// Per region: median R − G (display codes) over its pixels whose truth is at least the clip.
    static func cores(_ codes: [SIMD3<Double>], scene: HighlightTruthScenes.Scene) -> [Double] {
        scene.regions.map { region in
            var values = [Double]()
            for y in region.y {
                for x in region.x where Double(scene.truth[y * scene.width + x].max()) >= clip {
                    let c = codes[(scene.height - 1 - y) * scene.width + x]
                    values.append(c.x - c.y)
                }
            }
            return values.isEmpty ? .nan : values.sorted()[values.count / 2]
        }
    }

    static func codes(_ negative: Negative, _ a: Adjustments) throws -> [SIMD3<Double>] {
        EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(negative, a))
    }

    static func negatives(_ scene: HighlightTruthScenes.Scene) -> (estimated: Negative, measured: Negative) {
        let capture = scene.capture(darkFrames: [5, 10], addsNoise: true)
        let image = MeasuredHalationTests.image(capture.main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
        let estimated = Negative(image: image, contract: .sceneReferred, clipLevel: clip)
        return (estimated, estimated.withHighlightEnergy(capture.map))
    }

    /// The neutral +9 and +10 lamps and the tube: with Night Glow the core is neutral within 3 codes, with either look
    /// halation moves its R − G by at most 3 codes, and a rim of at least 10 codes surrounds it.
    @Test func measuredLampCoresPrintWhite() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let (estimated, measured) = Self.negatives(scene)
        var lines = ["Lamp cores, median R − G codes: region: measured | measured at halation 0 | estimate; measured rim"]
        for (name, look) in [("Night Glow", CuratedLooks.nightGlow), ("Tungsten 800", CuratedLooks.tungsten800)] {
            var a = look
            a.grain = 0
            var off = a
            off.halation = 0
            let m = Self.cores(try Self.codes(measured, a), scene: scene)
            let o = Self.cores(try Self.codes(measured, off), scene: scene)
            let e = Self.cores(try Self.codes(estimated, a), scene: scene)
            let rims = try MeasuredHalationOutcomeTests.rims(measured, a, scene: scene)
            for (i, region) in scene.regions.enumerated() {
                lines.append(String(format: "  %@ / %@: %6.1f | %6.1f | %6.1f; rim %6.1f", name, region.name, m[i], o[i], e[i], rims[i]))
                guard region.name.contains("+9") || region.name.contains("+10") else { continue }
                if name == "Night Glow" { #expect(abs(m[i]) <= 3, "\(name) \(region.name): core R − G \(m[i])") }
                #expect(abs(m[i] - o[i]) <= 3, "\(name) \(region.name): halation moves the core \(m[i] - o[i])")
                #expect(rims[i] >= 10, "\(name) \(region.name): rim \(rims[i])")
            }
        }
        print(lines.joined(separator: "\n"))
    }

    /// At halation 0 a map still changes the picture: the film receives the true light whatever the halation. Pixels
    /// with no clipped light (brightest channel under the clipped weight's start) move under 0.5 codes (Night Glow's
    /// local tone, a blur, carries the brighter cores a little: 0.05 codes measured); cores print as their true light.
    @Test func aMapExposesTheFilmAtHalationZero() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let (estimated, measured) = Self.negatives(scene)
        var lines = ["Halation 0, map vs none: region: core R − G with | without, largest code change in the region"]
        let start = Halation.highlightEnergyStartShare * Self.clip
        let main = Fixtures.linear(estimated.image)
        for (name, look) in [("Night Glow", CuratedLooks.nightGlow), ("Tungsten 800", CuratedLooks.tungsten800)] {
            var a = look
            a.grain = 0
            a.halation = 0
            let (with, without) = (try Self.codes(measured, a), try Self.codes(estimated, a))
            var unclipped = 0.0
            for i in with.indices where main[i].max() < start {
                unclipped = max(unclipped, simd_reduce_max(simd_abs(with[i] - without[i])))
            }
            #expect(unclipped < 0.5, "\(name): unclipped pixels moved \(unclipped) codes")
            let (coresWith, coresWithout) = (Self.cores(with, scene: scene), Self.cores(without, scene: scene))
            for (r, region) in scene.regions.enumerated() {
                var largest = 0.0
                for y in region.y {
                    for x in region.x {
                        let i = (scene.height - 1 - y) * scene.width + x
                        largest = max(largest, simd_reduce_max(simd_abs(with[i] - without[i])))
                    }
                }
                lines.append(
                    String(format: "  %@ / %@: %6.1f | %6.1f, %5.1f codes", name, region.name, coresWith[r], coresWithout[r], largest))
            }
            lines.append(String(format: "  %@: unclipped pixels moved at most %.1e codes", name, unclipped))
        }
        print(lines.joined(separator: "\n"))
    }

    /// A display-referred photo with a gain-map map (nightLamps as an SDR picture whose white is the clip, the HDR
    /// ratio up to the 3-stop headroom): away from the lamps and their halo (0.6 mm from any pixel over half of display
    /// white) the render is the same with and without the map within 0.5 codes; the lamps' change is reported.
    @Test func displayReferredMapLeavesTheRestOfThePrint() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let headroom = 8.0
        let display = scene.truth.map { simd_min($0 / Float(Self.clip), SIMD3(repeating: 1)) }
        let ratio = zip(scene.truth, display).map { truth, sdr in
            simd_min(simd_max(truth / Float(Self.clip), sdr), SIMD3(repeating: Float(headroom))) / simd_max(sdr, SIMD3(repeating: 1e-6))
        }
        let developer = EmulsionTestCase.sharedRenderer.developer
        let negative = try developer.sceneFromDisplay(
            MeasuredHalationTests.image(display, width: scene.width, height: scene.height, space: Fixtures.linearSRGB))
        let clipLevel = try #require(negative.clipLevel)
        let ratioImage = MeasuredHalationTests.image(ratio, width: scene.width, height: scene.height, space: nil)
        let trueLight = negative.image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: ratioImage])
        let saturated = ratio.map { SIMD3<Float>(repeating: $0.max() >= Float(0.98 * headroom) ? 1 : 0) }
        let map = try EmulsionTestCase.kernels.highlightEnergyMap(
            scene: negative.image, trueLight: trueLight,
            saturated: MeasuredHalationTests.image(saturated, width: scene.width, height: scene.height, space: nil), clipLevel: clipLevel,
            source: .gainMap, ceilingStops: log2(headroom))
        let lit = display.map { $0.max() >= 0.5 }
        let distance = HDRISceneRenders.ClippedRegions.nearestFeature(lit, width: scene.width, height: scene.height).distanceSquared
        let reach = 0.6 / Halation.millimetresPerPixel(longEdge: Double(scene.width))
        var lines = ["Display-referred with a gain-map map (max \(String(format: "%.2f", map.values.max() ?? 0)) × the clip level):"]
        for (name, look) in [("Night Glow", CuratedLooks.nightGlow), ("Tungsten 800", CuratedLooks.tungsten800)] {
            var a = look
            a.grain = 0
            let (with, without) = (try Self.codes(negative.withHighlightEnergy(map), a), try Self.codes(negative, a))
            var (far, farPixels) = (0.0, 0)
            for y in 0..<scene.height {
                for x in 0..<scene.width where distance[y * scene.width + x].squareRoot() > reach {
                    let i = (scene.height - 1 - y) * scene.width + x
                    far = max(far, simd_reduce_max(simd_abs(with[i] - without[i])))
                    farPixels += 1
                }
            }
            #expect(far <= 0.5, "\(name): \(far) codes away from the lamps")
            let (coresWith, coresWithout) = (Self.cores(with, scene: scene), Self.cores(without, scene: scene))
            lines.append(String(format: "  %@: away from the lamps (%d px) at most %.2f codes", name, farPixels, far))
            for (r, region) in scene.regions.enumerated() {
                lines.append(String(format: "    %@: core R − G %6.1f with | %6.1f without", region.name, coresWith[r], coresWithout[r]))
            }
        }
        print(lines.joined(separator: "\n"))
    }
}

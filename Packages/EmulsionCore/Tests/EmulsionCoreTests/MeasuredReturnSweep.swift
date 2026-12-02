import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The measured path's return constant swept against today's estimate path on the truth scenes at 3× (23 µm per pixel,
/// near the real-scene views' 18 µm), captured with dark frames {5, 10} (MOV-158). Per region and variant: the rim's
/// peak red excess (codes, halation on minus off), where it falls under half the peak and under 2 codes (mm from the
/// edge of the region's lit light, the film's method, docs/FILM-THEORY.md §6.1) and the core's median R − G. A
/// hypothesis check: `Halation.measuredMaxReturn` is not yet calibrated against real bracketed captures.
@Suite(.serialized, .enabled(if: TestEnvironment.highlightProof.isSet))
struct MeasuredReturnSweep {
    /// 0.05 is the sweep's documented upper bound, not the engine's value (`Halation.measuredMaxReturn`).
    static let returns = [0.005, 0.0125, 0.025, 0.05, 0.1]
    static let binMillimetres = HalationRim.binMillimetres
    static let reachMillimetres = 0.7
    static let peakWindowMillimetres = 0.5

    struct Rim {
        let peak: Double
        let halfWidth: Double?
        let gone: Double?
        let core: Double

        var cell: String {
            func mm(_ v: Double?) -> String { v.map { String(format: "%.3f", $0) } ?? "  –  " }
            return String(format: "%6.1f %@ %@ %5.1f", peak, mm(halfWidth), mm(gone), core)
        }
    }

    /// Each region's rim and core. Ring pixels are unlit (truth under `litShare` of the clip) within `reachMillimetres`
    /// of the scene's lit light, owned by the region whose box holds their nearest lit pixel.
    static func rims(
        on: [SIMD3<Double>], off: [SIMD3<Double>], scene: HighlightTruthScenes.Scene, litShare: Double
    ) -> [Rim] {
        let clip = HighlightTruthScenes.clipLevel
        let (width, height) = (scene.width, scene.height)
        let lit = scene.truth.map { Double($0.max()) >= litShare * clip }
        let (distanceSquared, nearest) = HDRISceneRenders.ClippedRegions.nearestFeature(lit, width: width, height: height)
        let mm = Halation.millimetresPerPixel(longEdge: Double(max(width, height)))
        let bins = Int((reachMillimetres / binMillimetres).rounded(.up)) + 1
        func excess(_ c: SIMD3<Double>) -> Double { c.x - (c.y + c.z) / 2 }
        return scene.regions.map { region in
            var groups = [[Double]](repeating: [], count: bins)
            var cores = [Double]()
            for y in region.y {
                for x in region.x {
                    let p = y * width + x
                    let k = (height - 1 - y) * width + x
                    if Double(scene.truth[p].max()) >= clip { cores.append(on[k].x - on[k].y) }
                }
            }
            for p in lit.indices where !lit[p] && nearest[p] >= 0 {
                let d = distanceSquared[p].squareRoot()
                guard d * mm <= reachMillimetres, region.contains(x: nearest[p] % width, y: nearest[p] / width) else { continue }
                let k = (height - 1 - p / width) * width + p % width
                groups[min(Int((d - 0.5) * mm / binMillimetres), bins - 1)].append(excess(on[k]) - excess(off[k]))
            }
            let medians: [Double?] = groups.map { $0.isEmpty ? nil : $0.sorted()[$0.count / 2] }
            let core = cores.isEmpty ? .nan : cores.sorted()[cores.count / 2]
            let window = Int(peakWindowMillimetres / binMillimetres)
            guard
                let (peakBin, peak) = medians.prefix(window).enumerated().compactMap({ i, v in v.map { (i, $0) } }).max(by: { $0.1 < $1.1 })
            else { return Rim(peak: 0, halfWidth: nil, gone: nil, core: core) }
            func fall(under level: Double) -> Double? {
                medians.indices.dropFirst(peakBin).first { (medians[$0] ?? .infinity) < level }.map { Double($0) * binMillimetres }
            }
            return Rim(peak: peak, halfWidth: fall(under: peak / 2), gone: peak > 2 ? fall(under: 2) : nil, core: core)
        }
    }

    static let scenes: [(scene: HighlightTruthScenes.Scene, litShare: Double)] = [
        (HighlightTruthScenes.nightLamps(), 0.5), (HighlightTruthScenes.nightLantern(), 0.5),
        (HighlightTruthScenes.daylightSmallBulbs(), 0.5), (HighlightTruthScenes.clippedSky(), 0.5),
        (HighlightTruthScenes.whiteSurface(), 0.5), (HighlightTruthScenes.backlitEdge(), 0.5),
        (HighlightTruthScenes.sunlitInterior(), 0.5),
        // The glints' surface is at half the clip: only the glints themselves are lit.
        (HighlightTruthScenes.specularGlints(), 1),
    ]

    @Test func returnSweepAgainstTheEstimate() throws {
        let renderers = try Self.returns.map { try Renderer(measuredMaxReturn: $0) }
        let header =
            "region: estimate | measured at k_max " + Self.returns.map { String(format: "%.4g", $0) }.joined(separator: " | ")
            + "; each: peak, half-width mm, gone (<2) mm, core R − G"
        var lines = ["Measured return sweep (3× truth scenes, dark frames {5, 10})", header]
        for (base, litShare) in Self.scenes {
            let scene = base.upsampled(by: 3)
            let capture = scene.capture(darkFrames: [5, 10], addsNoise: true)
            let image = MeasuredHalationTests.image(capture.main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
            let estimated = Negative(image: image, contract: .sceneReferred, clipLevel: HighlightTruthScenes.clipLevel)
            let measured = estimated.withHighlightEnergy(capture.map)
            for (lookName, look) in [("Night Glow", CuratedLooks.nightGlow), ("Tungsten 800", CuratedLooks.tungsten800)] {
                var a = look
                a.grain = 0
                var off = a
                off.halation = 0
                let shared = EmulsionTestCase.sharedRenderer
                let estimate = Self.rims(
                    on: EmulsionTestCase.codes(try shared.render(estimated, a)),
                    off: EmulsionTestCase.codes(try shared.render(estimated, off)), scene: scene, litShare: litShare)
                let measuredOff = EmulsionTestCase.codes(try shared.render(measured, off))
                let sweep = try renderers.map { renderer in
                    Self.rims(
                        on: EmulsionTestCase.codes(try renderer.render(measured, a)), off: measuredOff, scene: scene, litShare: litShare)
                }
                for (r, region) in scene.regions.enumerated() {
                    lines.append(
                        "  \(lookName) / \(scene.name) / \(region.name): \(estimate[r].cell) | "
                            + sweep.map { $0[r].cell }.joined(separator: " | "))
                    if region.name.hasPrefix("lamp") {
                        lines.append("    film (51 lamps): peak 67 (39–90), half-width 0.28–0.31, gone 0.45–0.55")
                    } else if region.name.hasPrefix("tube") {
                        lines.append("    film (tubes, look-only): peak 104–119, half-width 0.28–0.31, gone 0.45–0.55")
                    }
                    let peaks = sweep.map { $0[r].peak }
                    #expect(zip(peaks, peaks.dropFirst()).allSatisfy { $1 >= $0 - 0.5 }, "\(lookName) \(region.name): \(peaks)")
                }
            }
        }
        print(lines.joined(separator: "\n"))
    }
}

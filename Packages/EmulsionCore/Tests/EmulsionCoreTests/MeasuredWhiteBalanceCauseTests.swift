import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Why a version-1 map (stops over the developed clipped light) measured as shot added the wrong light at another white
/// balance, and that the measured light carried by `WhiteBalanceTransform` does not (MOV-158, docs/ENGINE.md "Measured
/// clipped highlights"): the nightLamps DNGs of `HighlightMeasurementFileTests`, developed as shot, at 5000 K and at
/// 3200 K tint 10. Per lamp, inside the lamp (true light over the scene's clip) and in the ring around it (the rest of
/// its box, 4 px wider): the clipped light c′ = S′·w′, the light the as-shot map (carried) and a map measured there add,
/// and the truth, an unclipped develop of the same scene 8 stops darker at that white balance, scaled back up. The
/// decoder's behaviour is pinned: Apple's highlight recovery rebuilds clipped light neutral, moved by one factor h.
struct MeasuredWhiteBalanceCauseTests {
    private static var developer: Developer { EmulsionTestCase.sharedRenderer.developer }
    private static let truthStops = 8.0
    private static let boxMargin = 4

    private struct Split {
        var inside = SIMD3<Double>.zero
        var ring = SIMD3<Double>.zero
        var insideCount = 0
        var ringCount = 0
    }

    @Test func clippedLightFollowsAGainUnlikeTheUnclippedLight() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let main = HighlightMeasurementFileTests.dng(scene, .linearRGB, stops: 0)
        let darkFrames = [5.0, 10].map {
            DarkFrame(data: HighlightMeasurementFileTests.dng(scene, .bayerRGGB, stops: $0), exposureStops: $0)
        }
        let unclipped = HighlightMeasurementFileTests.dng(scene, .linearRGB, stops: Self.truthStops)
        let asShotMap = try #require(try Self.developer.measureHighlights(main: main, darkFrames: darkFrames)).map
        let decoder = try #require(try Self.developer.rawDecoder(main, maxDimension: HighlightMeasurer.measurementLongEdge))
        let sampleDecoder = try #require(
            try Self.developer.rawDecoder(
                main, maxDimension: WhiteBalanceSample.longEdge, exposureAnchorStops: decoder.exposureAnchorStops))
        let asShotSample = try sampleDecoder.whiteBalanceSample(nil)
        let truthDecoder = try #require(
            try Self.developer.rawDecoder(
                unclipped, maxDimension: HighlightMeasurer.measurementLongEdge, exposureAnchorStops: decoder.exposureAnchorStops))
        let width = scene.width
        let lampClip = Float(HighlightTruthScenes.clipLevel)
        func isLamp(_ x: Int, _ y: Int) -> Bool { scene.truth[y * width + x].max() > lampClip }
        func split(_ region: HighlightTruthScenes.Region, _ value: (Int) -> SIMD3<Double>) -> Split {
            var result = Split()
            for y in max(region.y.lowerBound - Self.boxMargin, 0)..<min(region.y.upperBound + Self.boxMargin, scene.height) {
                for x in max(region.x.lowerBound - Self.boxMargin, 0)..<min(region.x.upperBound + Self.boxMargin, width) {
                    let v = value(y * width + x)
                    if isLamp(x, y) {
                        result.inside += v
                        result.insideCount += 1
                    } else {
                        result.ring += v
                        result.ringCount += 1
                    }
                }
            }
            return result
        }
        func rgb(_ p: [Float], _ i: Int) -> SIMD3<Double> { SIMD3(Double(p[i * 4]), Double(p[i * 4 + 1]), Double(p[i * 4 + 2])) }
        func f(_ v: SIMD3<Double>) -> String { String(format: "(%.1f, %.1f, %.1f) Σ %.1f", v.x, v.y, v.z, v.sum()) }
        func ratio(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> String {
            String(format: "(%.3f, %.3f, %.3f)", a.x / b.x, a.y / b.y, a.z / b.z)
        }

        struct Develop {
            let clip: Double
            let scene: [Float]
            let truth: [Float]
            let clipped: [Float]
            let addedAsShotMap: [Float]
            let addedMapThere: [Float]
        }
        let balances: [(String, CameraWhiteBalance?)] = [
            ("as shot", nil), ("5000 K", CameraWhiteBalance(temperature: 5000, tint: 0)),
            ("3200 K tint 10", CameraWhiteBalance(temperature: 3200, tint: 10)),
        ]
        var develops = [Develop]()
        for (_, balance) in balances {
            let negative = try decoder.negative(whiteBalance: balance)
            let clip = try #require(negative.clipLevel)
            let plain = try Kernels.floats(negative.image)
            let truth = try Kernels.floats(truthDecoder.negative(whiteBalance: balance).image).map { $0 * Float(exp2(Self.truthStops)) }
            let clipped = try Kernels.floats(EmulsionTestCase.sharedRenderer.kernels.clippedLight(of: negative.image, clipLevel: clip))
            let mapThere =
                balance == nil
                ? asShotMap
                : try #require(
                    try Self.developer.measureHighlights(
                        main: main, darkFrames: darkFrames, unmatched: .measuredBest, whiteBalance: balance)
                ).map
            let transform = try WhiteBalanceTransform(from: asShotSample, to: try sampleDecoder.whiteBalanceSample(balance))
            func added(_ map: HighlightEnergyMap, _ transform: WhiteBalanceTransform?) throws -> [Float] {
                let renderer = EmulsionTestCase.sharedRenderer
                let exposed = try Kernels.floats(
                    renderer.exposedScene(negative.withHighlightEnergy(map, whiteBalanceTransform: transform), Adjustments()))
                return zip(exposed, plain).map { $0 - $1 }
            }
            develops.append(
                Develop(
                    clip: clip, scene: plain, truth: truth, clipped: clipped, addedAsShotMap: try added(asShotMap, transform),
                    addedMapThere: try added(mapThere, nil)))
        }

        var lines = ["MOV-158 white-balance cause, nightLamps (linear main, Bayer {5,10}), per lamp: inside | ring"]
        var excess = [[Double]](repeating: [], count: balances.count)
        var ringClippedPixels = 0
        var ringAdded = 0.0
        var clippedGains = [SIMD3<Double>](repeating: .zero, count: balances.count)
        var unclippedGainSpread = [Double](repeating: 0, count: balances.count)
        for region in scene.regions {
            lines.append("  \(region.name)")
            let asShot = develops[0]
            let unclippedAsShot = split(region) { rgb(asShot.truth, $0) }
            let clippedAsShot = split(region) { rgb(asShot.scene, $0) }
            for (b, (name, _)) in balances.enumerated() {
                let d = develops[b]
                let weighted = split(region) { i in rgb(d.clipped, i).max() > 0 ? SIMD3(1, 0, 0) : .zero }
                let c = split(region) { rgb(d.clipped, $0) }
                let reused = split(region) { rgb(d.addedAsShotMap, $0) }
                let there = split(region) { rgb(d.addedMapThere, $0) }
                let truthAdded = split(region) { i in rgb(d.truth, i) - rgb(d.scene, i) }
                // The develop's gain on the lamp's unclipped light against its gain on the clipped main frame.
                let g = split(region) { rgb(d.truth, $0) }.inside / unclippedAsShot.inside
                let h = split(region) { rgb(d.scene, $0) }.inside / clippedAsShot.inside
                lines.append(
                    String(
                        format: "    %@: clip %.4f; w′>0 px %d | %d; unclipped gain g %@, clipped gain h %@", name, d.clip,
                        Int(weighted.inside.x), Int(weighted.ring.x), ratio(g, .one), ratio(h, .one)))
                lines.append("      c′ \(f(c.inside)) | \(f(c.ring))")
                lines.append("      added, as-shot map carried \(f(reused.inside)) | \(f(reused.ring))")
                lines.append("      added, map there   \(f(there.inside)) | \(f(there.ring))")
                lines.append("      truth T′ − S′      \(f(truthAdded.inside)) | \(f(truthAdded.ring))")
                lines.append(
                    String(
                        format: "      as-shot map / truth %+.1f%%, map there / truth %+.1f%%, as-shot map / map there %+.1f%%",
                        ((reused.inside + reused.ring).sum() / truthAdded.inside.sum() - 1) * 100,
                        ((there.inside + there.ring).sum() / truthAdded.inside.sum() - 1) * 100,
                        ((reused.inside + reused.ring).sum() / (there.inside + there.ring).sum() - 1) * 100))
                let reusedSum = (reused.inside + reused.ring).sum()
                let thereSum = (there.inside + there.ring).sum()
                excess[b].append(reusedSum / thereSum - 1)
                ringClippedPixels += Int(weighted.ring.x)
                ringAdded += reused.ring.sum() + there.ring.sum()
                clippedGains[b] = h
                unclippedGainSpread[b] = g.max() / g.min()
            }
        }
        lines.append("  as-shot map carried ÷ the map there's, per lamp:")
        for (b, (name, _)) in balances.enumerated() {
            lines.append("    \(name): " + excess[b].map { String(format: "%+.1f%%", $0 * 100) }.joined(separator: ", "))
        }
        lines.append("  a clipped lamp centre (r8 +10) and an unclipped ground pixel, Apple's decode with highlight recovery on | off:")
        for (name, balance) in balances {
            var found = [String]()
            for recovery in [true, false] {
                let raw = try #require(CIRAWFilter(imageData: main, identifierHint: nil))
                Developer.bypassAppleRendering(raw)
                raw.isHighlightRecoveryEnabled = recovery
                if let balance {
                    raw.neutralTemperature = Float(balance.temperature)
                    raw.neutralTint = Float(balance.tint)
                }
                let image = try #require(raw.outputImage)
                let p = try Kernels.floats(image)
                let (lamp, ground) = (130 * width + 260, 300 * width + 400)
                found.append("lamp \(f(rgb(p, lamp))) ground \(f(rgb(p, ground) * 100))/100")
            }
            lines.append("    \(name): " + found.joined(separator: " | "))
        }
        print(lines.joined(separator: "\n"))
        // The cause: highlight recovery rebuilds a fully clipped pixel as neutral white, at a level that moves with white
        // balance by one factor h (2.45 at 3200 K tint 10), while unclipped light moves by per-channel gains (0.33 to
        // 2.67). A version-1 map's light was c′·(2^stops − 1) with c′ = h·c, so it added h × its as-shot light, neutral,
        // where the truth is g·T − h·S (+86% to +225% per lamp, measured before the redesign). The map now stores the
        // measured light, which replaces c′ and is carried by the fitted transform, so h drops out. No pixel outside a
        // lamp is clipped at any balance (not a spreading plateau), and nothing is added there.
        let h = clippedGains[2]
        #expect(ringClippedPixels == 0 && ringAdded == 0)
        #expect(h.max() / h.min() < 1.01 && h.x > 2.3, "clipped gain \(h)")
        #expect(unclippedGainSpread[2] > 5, "unclipped gain spread \(unclippedGainSpread[2])")
        #expect(excess.allSatisfy { $0.allSatisfy { abs($0) <= MeasuredWhiteBalanceTests.acceptance } }, "\(excess)")
    }
}

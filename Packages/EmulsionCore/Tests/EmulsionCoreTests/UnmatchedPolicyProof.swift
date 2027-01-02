import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Which `UnmatchedPolicy` gets closest to the truth (MOV-158): on night traffic (lights that moved or vanished) and on
/// a daylight scene whose dark frames disagree slightly (exposure ±5% off Exif, half a cell shifted, noise). Per region,
/// the halation source's energy against the truth map's (log2 of the summed layer exposure), and the rendered rim
/// (`MeasuredHalationOutcomeTests.rims`), for each policy next to the truth map and today's estimate alone. Renders go
/// to `EMULSION_MOV158_PROOF_DIR` as JPEGs when it is set (never committed).
@Suite(.serialized, .enabled(if: TestEnvironment.highlightProof.isSet))
struct UnmatchedPolicyProof {
    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        var testDescription: String { name }

        var frames: SimulatedFrames {
            switch name {
            case "nightTraffic":
                SimulatedFrames(HighlightTruthScenes.nightTraffic(), darkFrames: [.init(nominalStops: 5), .init(nominalStops: 10)])
            default:
                SimulatedFrames(
                    HighlightTruthScenes.daylightDisagreement(),
                    darkFrames: [.init(nominalStops: 5, exposureError: 1.05), .init(nominalStops: 10, exposureError: 0.95)])
            }
        }
    }

    static let cases = [Case(name: "nightTraffic"), Case(name: "daylightDisagreement")]
    static let offPeerMovers: Set = ["headlights r5 +11 moved 60px", "headlights r5 +7 moved 60px"]
    static let looks = [("Night Glow", CuratedLooks.nightGlow), ("Tungsten 800", CuratedLooks.tungsten800)]

    struct Variant {
        let name: String
        let negative: Negative
    }

    @Test(arguments: cases)
    func policiesAgainstTruth(_ testCase: Case) throws {
        let frames = testCase.frames
        let scene = frames.scene
        var variants = [Variant(name: "truth map", negative: frames.negative.withHighlightEnergy(try frames.truthMap()))]
        var lines = ["Unmatched policy, \(scene.name) (dark frames \(frames.captures.map(\.nominalStops)))"]
        for policy in UnmatchedPolicy.allCases {
            let result = try frames.measure(policy)
            variants.append(Variant(name: policy.rawValue, negative: frames.negative.withHighlightEnergy(result.map)))
            let s = result.shares
            lines.append(
                String(
                    format: "  %@: shares measured %.3f matched %.3f lower bound %.3f unmatched %.3f; calibrated %@; shifts %@",
                    policy.rawValue, s.measured, s.matched, s.lowerBound, s.unmatched,
                    result.darkFrames.map { String(format: "%.3f", $0.calibratedStops) }.joined(separator: ","),
                    result.darkFrames.map { String(format: "(%.2f,%.2f)", $0.registrationShiftX, $0.registrationShiftY) }.joined(
                        separator: ",")))
        }
        variants.append(Variant(name: "estimate only", negative: frames.negative))
        let names = variants.map(\.name)
        for (lookName, look) in Self.looks {
            var a = look
            a.grain = 0
            let sources = try variants.map { try Self.halationSource($0.negative, a) }
            let rims = try variants.map { try MeasuredHalationOutcomeTests.rims($0.negative, a, scene: scene) }
            var plain = a
            plain.highlightEnergyStops = 0
            let plainRims = try MeasuredHalationOutcomeTests.rims(frames.negative, plain, scene: scene)
            lines.append("  \(lookName): source error vs truth map (stops) | rim (codes); columns " + names.joined(separator: " / "))
            for (r, region) in scene.regions.enumerated() {
                let truth = Self.energy(sources[0], region, scene: scene)
                let errors = sources.map { log2(Self.energy($0, region, scene: scene) / truth) }
                let column = { (name: String) in names.firstIndex(of: name) ?? 0 }
                let best = column(UnmatchedPolicy.measuredBest.rawValue)
                // Unmatched movers brighter or dimmer than the photo's measured lights: the capped estimate's cap is the
                // peers' median boost, so it is not expected to hold there (reported, not asserted).
                if !Self.offPeerMovers.contains(region.name) {
                    #expect(abs(errors[best]) < 0.1, "\(lookName) \(region.name): \(errors[best]) stops")
                    #expect(abs(rims[best][r] - rims[0][r]) < 2, "\(lookName) \(region.name): rim \(rims[best][r]) vs \(rims[0][r])")
                }
                if scene.name == "daylightDisagreement" {
                    let estimate = column(UnmatchedPolicy.estimate.rawValue)
                    #expect(errors[estimate] <= 1 && rims[estimate][r] - rims[0][r] <= 2, "estimate over-boosts \(region.name)")
                }
                lines.append(
                    "    " + region.name.padding(toLength: 30, withPad: " ", startingAt: 0)
                        + errors.map { String(format: "%+6.2f", $0) }.joined(separator: " ") + " | "
                        + rims.map { String(format: "%6.1f", $0[r]) }.joined(separator: " ") + String(format: " | plain %.1f", plainRims[r])
                )
            }
            try Self.writeProof(variants, a, scene: scene, look: lookName)
        }
        print(lines.joined(separator: "\n"))
    }

    /// The halation source (layer exposure, rgb) the renderer would convolve, as `renderFilm` chooses it.
    static func halationSource(_ negative: Negative, _ a: Adjustments) throws -> [Float] {
        let renderer = EmulsionTestCase.sharedRenderer
        let kernels = renderer.kernels
        let a = a.clamped()
        let scene = try renderer.exposedScene(negative, a)
        let exposure: [Any] = CIVector.rows(of: a.model.sensitivity) + [a.printSaturation]
        let measured = try renderer.measuredHighlights(of: negative, a)
        var estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?
        if a.usesClippedHighlightEstimate, measured?.map.hasLowerBounds ?? true, let clipLevel = negative.clipLevel,
            let energy = Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: clipLevel)
        {
            estimate = (
                energy, try kernels.clippedHighlights(of: measured?.clippedScene ?? scene, clipLevel: clipLevel, light: measured?.light)
            )
        }
        let source: CIImage
        if let measured {
            source = try kernels.measuredHalationSource(of: scene, measured, exposure: exposure, estimate: estimate)
        } else if let estimate {
            source = try kernels.estimatedHalationSource(of: scene, estimate, exposure: exposure)
        } else {
            source = try kernels.run(kernels.halationSource, scene.extent, [scene] + exposure)
        }
        return try Kernels.floats(source)
    }

    /// Σ of the source's three layers over a region (top row first, as `Kernels.floats`).
    static func energy(_ source: [Float], _ region: HighlightTruthScenes.Region, scene: HighlightTruthScenes.Scene) -> Double {
        var sum = 0.0
        for y in region.y {
            for x in region.x {
                let i = (y * scene.width + x) * 4
                sum += Double(source[i] + source[i + 1] + source[i + 2])
            }
        }
        return sum
    }

    private static func writeProof(_ variants: [Variant], _ a: Adjustments, scene: HighlightTruthScenes.Scene, look: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["EMULSION_MOV158_PROOF_DIR"] else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let renderer = EmulsionTestCase.sharedRenderer
        let lookName = look.lowercased().replacingOccurrences(of: " ", with: "-")
        for variant in variants {
            let file = directory.appendingPathComponent(
                "\(scene.name).\(lookName).\(variant.name.replacingOccurrences(of: " ", with: "-")).jpg")
            try renderer.export(renderer.render(variant.negative, a), format: .jpeg, quality: 0.95).write(to: file)
        }
    }
}

import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// How well a measured highlight energy map recovers clipped light in the truth scenes (MOV-158).
/// Stops are energy-weighted over a region's clipped pixels: log2(Σ w·T / Σ w·S), summed over channels; the map is
/// sampled as the halation kernel samples it (`HighlightEnergyMap.sampled`).
struct HighlightEnergyProof {
    /// Every single-frame depth with `EMULSION_MOV158_PROOF`; on CI only the two the outcome checks.
    private static let darkFrameStops: [Double] = TestEnvironment.highlightProof.isSet ? [3, 4, 5, 6, 7, 8] : [6, 8]
    /// Single dark frames held to the outcome below, and the two-frame set held to the full tolerance.
    private static let checkedSingleFrames: [Double] = [6, 8]
    private static let pairedFrames: [Double] = [5, 10]
    /// One map cell at 512 px (block 1).
    private static let cellShift = (dx: 1, dy: -1)
    /// A hand's shift on a 2048 px frame (block 2), 1.5 cells.
    private static let handShift = (dx: 3, dy: -2)
    /// The current look's default on the MOV-148 branch, as stops over the clip; the full hand rule is compared there.
    private static let assumedConstantStops = 8.8
    /// A region is reported as mostly a lower bound above this share.
    private static let mostlyLowerBound = 0.5

    private struct RegionResult {
        let trueStops: Double?
        /// Error in stops of the recovered energy against the truth; nil for a region with nothing clipped.
        let errorStops: Double?
        /// Energy the map adds, as a share of the region's scene light; exactly 0 when it adds nothing.
        let addedEnergy: Double
        let lowerBoundShare: Double
        let constantErrorStops: Double?
        var measuredStops: Double? { trueStops.flatMap { t in errorStops.map { t + $0 } } }
    }

    @Test(arguments: TestEnvironment.highlightScenes(HighlightTruthScenes.all().map(\.name)))
    func recoveredStopsAgainstTruth(sceneName: String) throws {
        let scene = try #require(HighlightTruthScenes.all().first { $0.name == sceneName })
        var lines = [
            "Highlight energy map vs truth (clip \(HighlightTruthScenes.clipStops) stops over mid-gray; noise on, SNR 100 at the clip;"
                + " error = recovered - true stops; * = region mostly a lower bound; {5,10} = two dark frames merged)",
            "scene / region                          true | "
                + Self.darkFrameStops.map { "N=\(Int($0))".padding(toLength: 7, withPad: " ", startingAt: 0) }.joined(separator: " ")
                + " | {5,10}  | {5,10} 1px | b@N6 | const 8.8",
        ]
        let noiseless = scene.capture(darkFrameStops: 8, addsNoise: false).main
        let captures = Self.darkFrameStops.map { scene.capture(darkFrameStops: $0, addsNoise: true) }
        let paired = scene.capture(darkFrames: Self.pairedFrames, addsNoise: true)
        let shifted =
            TestEnvironment.highlightProof.isSet
            ? scene.capture(darkFrames: Self.pairedFrames, addsNoise: true, shift: Self.cellShift) : nil
        for region in scene.regions {
            let results = captures.map { Self.measure(region, scene: scene, noiseless: noiseless, capture: $0) }
            let pairedResult = Self.measure(region, scene: scene, noiseless: noiseless, capture: paired)
            let shiftedCell = shifted.map { Self.cell(Self.measure(region, scene: scene, noiseless: noiseless, capture: $0)) } ?? "   –   "
            let atSix = try #require(zip(Self.darkFrameStops, results).first { $0.0 == 6 }?.1)
            let label = "\(scene.name) / \(region.name)".padding(toLength: 38, withPad: " ", startingAt: 0)
            let cells = results.map(Self.cell).joined(separator: " ")
            lines.append(
                "\(label) \(Self.format(atSix.trueStops)) | \(cells) | \(Self.cell(pairedResult)) | \(shiftedCell)    | "
                    + String(format: "%.2f", atSix.lowerBoundShare) + " | \(Self.format(atSix.constantErrorStops))")
            Self.expectOutcome(region, pairedResult, singleFrame: nil)
            for stops in Self.checkedSingleFrames {
                let result = try #require(zip(Self.darkFrameStops, results).first { $0.0 == stops }?.1)
                Self.expectOutcome(region, result, singleFrame: stops)
            }
        }
        print(lines.joined(separator: "\n"))
    }

    /// nightLamps 4× larger (block 2), the two dark frames shifted by a hand's (3, −2) px: 1.5 cells.
    @Test(.enabled(if: TestEnvironment.highlightProof.isSet)) func handShiftOnALargeFrame() throws {
        let scene = HighlightTruthScenes.nightLamps().upsampled(by: 4)
        let noiseless = scene.capture(darkFrameStops: 10, addsNoise: false).main
        let capture = scene.capture(darkFrames: Self.pairedFrames, addsNoise: true, shift: Self.handShift)
        let still = scene.capture(darkFrames: Self.pairedFrames, addsNoise: true)
        #expect(capture.map.width == 1024)
        var lines = ["Highlight energy map, nightLamps at 2048 px (block 2), dark frames {5,10}: error in stops still | shifted (3, -2) px"]
        for region in scene.regions {
            let moved = Self.measure(region, scene: scene, noiseless: noiseless, capture: capture)
            let held = Self.measure(region, scene: scene, noiseless: noiseless, capture: still)
            lines.append(
                region.name.padding(toLength: 20, withPad: " ", startingAt: 0) + " \(Self.format(held.trueStops)) | "
                    + "\(Self.cell(held)) | \(Self.cell(moved))")
        }
        lines.append(String(format: "unmatched share still %.3f, shifted %.3f", still.map.unmatchedShare, capture.map.unmatchedShare))
        print(lines.joined(separator: "\n"))
    }

    /// Regions with clipped light are held to their tolerance; a single dark frame that saturated on a lamp must flag it
    /// and reach its own ceiling. Regions with nothing clipped get at most 0.01 stops (noise can touch the clipped weight).
    private static func expectOutcome(_ region: HighlightTruthScenes.Region, _ result: RegionResult, singleFrame: Double?) {
        let tolerances: [(prefix: String, stops: Double)] = [
            ("lamp", 0.15), ("tube", 0.15), ("lantern", 0.15), ("bulbs", 0.25), ("sky", 0.25), ("glints", 0.5),
        ]
        guard let tolerance = tolerances.first(where: { region.name.hasPrefix($0.prefix) })?.stops else {
            #expect(result.trueStops == nil && log2(1 + result.addedEnergy) <= 0.01, "\(region.name) must stay unmeasured")
            return
        }
        let isSource = ["lamp", "tube", "lantern"].contains { region.name.hasPrefix($0) }
        if let singleFrame, isSource, result.lowerBoundShare > mostlyLowerBound {
            #expect(result.lowerBoundShare > 0.9, "\(region.name) at N = \(singleFrame): b \(result.lowerBoundShare)")
            let measured = result.measuredStops ?? 0
            #expect(measured >= singleFrame - 0.1, "\(region.name) at N = \(singleFrame): \(measured) stops")
            return
        }
        let error = result.errorStops ?? .infinity
        #expect(abs(error) <= tolerance, "\(region.name)\(singleFrame.map { " at N = \($0)" } ?? ""): \(error) stops")
    }

    private static func measure(
        _ region: HighlightTruthScenes.Region, scene: HighlightTruthScenes.Scene, noiseless: [SIMD3<Float>], capture: HighlightCapture
    ) -> RegionResult {
        let energy = Halation.clippedRange(clipLevel: HighlightTruthScenes.clipLevel)
        var (trueEnergy, clippedScene, recovered, assumed, weight, lowerBound) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        var (added, sceneLight) = (0.0, 0.0)
        for y in region.y {
            for x in region.x {
                let i = y * scene.width + x
                let s0 = SIMD3<Double>(noiseless[i])
                let w0 = Halation.clippedWeight(s0, energy: energy)
                trueEnergy += w0 * SIMD3<Double>(scene.truth[i]).sum()
                clippedScene += w0 * s0.sum()
                let s = SIMD3<Double>(capture.main[i])
                let w = Halation.clippedWeight(s, energy: energy)
                let sampled = capture.map.sampled(atPixelX: x, y: y)
                let share = sampled.w
                let light = Halation.addedLight(
                    clippedLight: Halation.clippedLight(s, energy: energy), measuredLight: SIMD3(sampled.x, sampled.y, sampled.z),
                    lightTransform: HighlightTruthScenes.clipLevel * matrix_identity_double3x3, energy: energy)
                recovered += (w * s + light).sum()
                added += light.sum()
                assumed += w * s.sum() * exp2(assumedConstantStops)
                sceneLight += s.sum()
                weight += w
                lowerBound += w * share
            }
        }
        guard clippedScene > 0 else {
            return RegionResult(
                trueStops: nil, errorStops: nil, addedEnergy: added / sceneLight, lowerBoundShare: 0, constantErrorStops: nil)
        }
        return RegionResult(
            trueStops: log2(trueEnergy / clippedScene), errorStops: log2(recovered / trueEnergy), addedEnergy: added / sceneLight,
            lowerBoundShare: weight > 0 ? lowerBound / weight : 0, constantErrorStops: log2(assumed / trueEnergy))
    }

    private static func cell(_ result: RegionResult) -> String {
        guard let error = result.errorStops else {
            return result.addedEnergy == 0 ? "  0    " : String(format: "+%.0e", result.addedEnergy)
        }
        return String(format: "%+.3f", error) + (result.lowerBoundShare > mostlyLowerBound ? "*" : " ")
    }

    private static func format(_ stops: Double?) -> String { stops.map { String(format: "%+6.3f", $0) } ?? "    - " }
}

import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// A preview with its full-size clipped light adds the light a measured map gives at full size (MOV-158): the light the
/// true light adds over the clipped scene, summed over the frame (times each pixel's area), at 1/2 and 1/4 size against
/// full size, on the truth map and on the map measured from dark frames (whose noisy lamp edges reach 14 stops).
/// Stops sampled at the preview lost or, spread to their largest, multiplied it (4.7× at 1/2 size, 9.8× at 1/4).
@Suite(.serialized)
struct MeasuredPreviewConservationTests {
    static let scenes = ["nightLamps", "nightLantern", "daylightSmallBulbs", "adjacentLamps"]
    /// The added light of a preview within this share of full size's, per channel.
    static let tolerance = 0.02

    @Test(arguments: TestEnvironment.highlightScenes(scenes, ci: ["nightLamps", "adjacentLamps"]), [false, true])
    func previewsAddTheFullSizeLight(_ name: String, measuredMap: Bool) throws {
        let scene =
            switch name {
            case "nightLamps": HighlightTruthScenes.nightLamps()
            case "nightLantern": HighlightTruthScenes.nightLantern()
            case "daylightSmallBulbs": HighlightTruthScenes.daylightSmallBulbs()
            default: HighlightTruthScenes.adjacentLamps()
            }
        let frames = SimulatedFrames(scene, darkFrames: [.init(nominalStops: 5), .init(nominalStops: 10)])
        let renderer = EmulsionTestCase.sharedRenderer
        let map = measuredMap ? try frames.measure(.measuredBest).map : try frames.truthMap()
        let full = frames.negative.withHighlightEnergy(map)
        let light = try #require(try renderer.measureClippedLight(of: frames.negative))
        var a = Adjustments.neutral
        (a.halation, a.backing, a.grain) = (1, .unbacked, 0)
        var added = [SIMD3<Double>]()
        for longEdge in [scene.width, scene.width / 2, scene.width / 4] {
            let preview = try renderer.preview(full, longestEdge: CGFloat(longEdge), clippedLight: light)
            let measured = try #require(try renderer.measuredHighlights(of: preview, a.clamped()))
            let area = pow(Double(scene.width) / preview.image.extent.width, 2)
            added.append(
                (Self.sum(try Kernels.floats(renderer.kernels.trueLight(measured))) - Self.sum(try Kernels.floats(preview.image))) * area)
        }
        let errors = added.dropFirst().map { (($0 - added[0]) / added[0]) }
        print(
            "MOV-158 added light, \(name) \(measuredMap ? "measured" : "truth") map: full "
                + String(format: "%.4g %.4g %.4g", added[0].x, added[0].y, added[0].z) + "; 1/2, 1/4 off by "
                + errors.map { String(format: "%+.3f%% %+.3f%% %+.3f%%", 100 * $0.x, 100 * $0.y, 100 * $0.z) }.joined(separator: "; "))
        for error in errors { #expect(simd_reduce_max(simd_abs(error)) < Self.tolerance, "\(name): \(error)") }
    }

    static func sum(_ pixels: [Float]) -> SIMD3<Double> {
        stride(from: 0, to: pixels.count, by: 4).reduce(.zero) { sum, i in
            sum + SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]))
        }
    }
}

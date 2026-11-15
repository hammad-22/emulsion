import CoreGraphics
import Foundation
import Testing

@testable import EmulsionCore

/// Real-file check that full-size renders with the clipped-highlight estimate match an independent render (MOV-147).
@Suite(.enabled(if: RAWDevelopSupport.samplesFolders != nil), .serialized)
struct ClippedHighlightFullSizeTests {
    /// Synthetic DNGs never triggered the corruption; real files did intermittently (docs/ENGINE.md).
    @Test func estimateRendersMatchABufferedDevelop() throws {
        let urls = try RAWDevelopSupport.sampleURLs()
        try #require(!urls.isEmpty, "EMULSION_RAW_SAMPLES lists no .dng files")
        let renderer = try Renderer()
        for url in urls {
            let data = try Data(contentsOf: url)
            for stops in [1.0, 2, 3] {
                var a = CuratedLooks.tungsten800
                a.highlightEnergyStops = stops
                let developed = try renderer.developer.develop(data, whiteBalance: a.developWhiteBalance)
                // Independent: the contrast-0 decode rendered alone (MOV-147's reference), not the develop's buffer.
                let independent = try FullSizeRenderTests.referenceNegative(
                    data, anchor: developed.exposureAnchorStops, whiteBalance: a.developWhiteBalance)
                let reference = try renderer.export(renderer.render(independent, a), format: .jpeg)
                let export = try renderer.export(renderer.render(developed, a), format: .jpeg)
                let worst = try #require(
                    TileComparison.decoded(export).flatMap { image in
                        TileComparison.decoded(reference).flatMap { TileComparison.worstTile(image, against: $0) }
                    })
                #expect(worst.codes < TileComparison.corruptionThreshold, "\(url.lastPathComponent) at \(stops) stops: \(worst)")
            }
        }
    }
}

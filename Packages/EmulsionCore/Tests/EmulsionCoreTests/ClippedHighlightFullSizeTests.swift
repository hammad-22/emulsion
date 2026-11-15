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
                let develop = { try renderer.developer.develop(data, whiteBalance: a.developWhiteBalance) }
                let reference = try renderer.export(renderer.render(renderer.materialize(develop()), a), format: .jpeg)
                let export = try renderer.export(renderer.render(develop(), a), format: .jpeg)
                let worst = try #require(
                    TileComparison.decoded(export).flatMap { image in
                        TileComparison.decoded(reference).flatMap { TileComparison.worstTile(image, against: $0) }
                    })
                #expect(worst.codes < TileComparison.corruptionThreshold, "\(url.lastPathComponent) at \(stops) stops: \(worst)")
            }
        }
    }
}

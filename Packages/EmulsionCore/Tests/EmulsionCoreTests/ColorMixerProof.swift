import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Before/after renders of the color mixer (MOV-67): a hue sweep and the local CC0 DNGs.
/// Opt-in: EMULSION_PROOF_DIR=<output directory>, and EMULSION_RAW_SAMPLES for the photos.
@Suite(.enabled(if: TestEnvironment.proofDirectory.isSet))
struct ColorMixerProof {
    private static let edits: [(name: String, adjustments: Adjustments)] = [
        ("before", .neutral),
        ("deep-blue", RegressionCase.adjust { $0.colorMixer[.blue] = .init(hue: -0.3, saturation: 0.6, luminance: -0.8) }),
        ("green-to-aqua", RegressionCase.adjust { $0.colorMixer[.green].hue = 1 }),
        ("greens-gray", RegressionCase.adjust { for band in [ColorMixer.Band.yellow, .green] { $0.colorMixer[band].saturation = -1 } }),
        (
            "opposed-hues",
            RegressionCase.adjust { a in
                for (i, band) in ColorMixer.Band.allCases.enumerated() { a.colorMixer[band].hue = i.isMultiple(of: 2) ? 1 : -1 }
            }
        ),
    ]

    /// OKLab hue left to right, chroma over lightness from 0 at the bottom to 0.2 at the top.
    @Test func writeHueSweeps() throws {
        let directory = try RAWDevelopProofRenders.outputFolder()
        let (width, height) = (1080, 240)
        let sweep = Fixtures.image(width: width, height: height, space: SceneFixtures.linear) { x, y in
            let hue = Double(x) / Double(width) * 2 * .pi
            let chroma = 0.55 * 0.2 * Double(y) / Double(height - 1)
            return SIMD3<Float>(OKLab.sRGB(fromLab: SIMD3(0.55, chroma * cos(hue), chroma * sin(hue))))
        }
        for edit in Self.edits {
            try EmulsionTestCase.writePNG(
                try EmulsionTestCase.render(sweep, edit.adjustments), to: directory.appending(path: "sweep-\(edit.name).png"))
        }
    }

    @Test(.enabled(if: RAWDevelopSupport.samplesFolders != nil))
    func writePhotos() throws {
        let directory = try RAWDevelopProofRenders.outputFolder()
        let renderer = EmulsionTestCase.sharedRenderer
        for url in try RAWDevelopProofRenders.cc0Samples() {
            let negative = try renderer.materialize(try renderer.developer.develop(Data(contentsOf: url), maxDimension: 1600))
            for edit in Self.edits {
                try EmulsionTestCase.writePNG(
                    try renderer.render(negative, edit.adjustments),
                    to: directory.appending(path: "\(url.deletingPathExtension().lastPathComponent)-\(edit.name).png"))
            }
        }
    }
}

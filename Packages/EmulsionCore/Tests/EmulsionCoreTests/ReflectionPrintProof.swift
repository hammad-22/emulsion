import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// Print film beside the made-up paper of `SyntheticPaper` (MOV-213) and slide of `SyntheticSlide` (MOV-221), look only:
/// no real paper or slide is shown.
/// Opt-in: EMULSION_PROOF_DIR=<output directory>, and EMULSION_RAW_SAMPLES for the photos.
@Suite(.enabled(if: TestEnvironment.proofDirectory.isSet))
struct ReflectionPrintProof {
    private static func prints() throws -> [(name: String, model: FilmModel)] {
        [
            ("film", FilmLook.stock), ("glossy", try SyntheticPaper.model(surface: SyntheticPaper.glossySurface)),
            ("matte", try SyntheticPaper.model(surface: SyntheticPaper.matteSurface)), ("slide", try SyntheticSlide.model()),
            ("slide-tungsten", try SyntheticSlide.model(light: .tungstenProjector)),
        ]
    }

    private func write(_ scene: CIImage, named name: String) throws {
        let directory = try RAWDevelopProofRenders.outputFolder()
        let kernels = EmulsionTestCase.kernels
        for print in try Self.prints() {
            let image = try kernels.run(
                kernels.printing(on: print.model).filmSystemPlain, scene.extent, [scene] + print.model.kernelArguments())
            try EmulsionTestCase.writePNG(image, to: directory.appending(path: "\(name)-\(print.name).png"))
        }
    }

    @Test func writeWedge() throws {
        try write(PrintStageChecks.wedge(), named: "wedge")
    }

    @Test(.enabled(if: RAWDevelopSupport.samplesFolders != nil))
    func writePhotos() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        for url in try RAWDevelopProofRenders.cc0Samples() {
            let negative = try renderer.materialize(try renderer.developer.develop(Data(contentsOf: url), maxDimension: 1600))
            try write(negative.image, named: url.deletingPathExtension().lastPathComponent)
        }
    }
}

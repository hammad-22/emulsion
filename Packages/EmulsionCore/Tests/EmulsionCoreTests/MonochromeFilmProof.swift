import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// Color film beside the black-and-white fit of `MonochromeFixture` (MOV-222), look only: not checked against real film.
/// Opt-in: EMULSION_PROOF_DIR=<output directory>, and EMULSION_RAW_SAMPLES for the photos.
@Suite(.enabled(if: TestEnvironment.proofDirectory.isSet))
struct MonochromeFilmProof {
    private static let renderer = EmulsionTestCase.sharedRenderer

    private func write(_ negative: Negative, _ a: Adjustments, model: FilmModel, to name: String) throws {
        let image = try Self.renderer.renderFilm(negative, a, model: model)
        try EmulsionTestCase.writePNG(image, to: RAWDevelopProofRenders.outputFolder().appending(path: name + ".png"))
    }

    private func writeGrades(_ negative: Negative, _ a: Adjustments, named name: String) throws {
        try write(negative, a, model: FilmLook.stock, to: "\(name)-color")
        for isoRange in [130.0, 90, 60] {
            try write(negative, a, model: MonochromeFixture.model(isoRange: isoRange), to: "\(name)-iso-r\(Int(isoRange))")
        }
    }

    @Test func writeWedge() throws {
        try writeGrades(Negative(image: PrintStageChecks.wedge(), contract: .sceneReferred), .neutral, named: "wedge")
    }

    /// A lamp of each color with halation and grain.
    @Test func writeLamps() throws {
        let lights: [SIMD3<Float>] = [[60, 60, 60], [60, 6, 3], [3, 6, 60]]
        let lamps = Fixtures.image(width: 900, height: 300, space: SceneFixtures.linearP3) { x, y in
            hypot(Float(x % 300 - 150), Float(y - 150)) < 25 ? lights[x / 300] : SIMD3(repeating: 0.02)
        }
        var a = Adjustments()
        (a.halation, a.backing) = (1, .unbacked)
        try writeGrades(Negative(image: lamps, contract: .sceneReferred), a, named: "lamps")
    }

    @Test(.enabled(if: RAWDevelopSupport.samplesFolders != nil))
    func writePhotos() throws {
        for url in try RAWDevelopProofRenders.cc0Samples() {
            let negative = try Self.renderer.materialize(
                try Self.renderer.developer.develop(Data(contentsOf: url), maxDimension: 1600))
            try writeGrades(
                negative.withoutGlowCache, Adjustments(), named: url.deletingPathExtension().lastPathComponent)
        }
    }
}

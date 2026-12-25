import EmulsionFixtures
import Testing
import simd

@testable import EmulsionCore
@testable import EmulsionFit

@Suite("Look-matching benchmark renders as the GPU kernels do (MOV-209)")
struct LookMatchingRenderTests {
    /// The benchmark's Swift render (`FilmModel.render` + the `fitP3` mirror) matches the renderer's film kernel on
    /// every held-out scene, the saturated neon above the P3 boundary included. Regression: the mirror clamped negative
    /// channels before OKLab, which the kernel doesn't, and missed it by up to 0.17 linear on saturated blues.
    @Test(arguments: [(color: 0.0, warmth: 0.0), (color: 0.6, warmth: 0.0), (color: 0.6, warmth: 0.4), (color: -0.5, warmth: -0.3)])
    func benchmarkMatchesTheRenderer(color: Double, warmth: Double) throws {
        var edit = Adjustments.neutral
        (edit.color, edit.warmth) = (color, warmth)
        let recipe = LookMatchingRecipe(printerLights: edit.printerLights, saturation: edit.printSaturation)
        let scenes = LookMatchingEvaluationReport.SceneCategory.allCases.flatMap { LookMatchingBenchmark.heldOutScenes[$0] ?? [] }
        let saturated = scenes + [SIMD3(0.012, 0.012, 2.16), SIMD3(0.02, 1.9, 0.01), SIMD3(2.2, 0.01, 0.02)]
        let image = Fixtures.row(saturated.map { SIMD3<Float>($0) }, space: SceneFixtures.linearP3)
        let rendered = try Renderer().render(Negative(image: image, contract: .sceneReferred), edit)
        let gpu = Fixtures.encodedFloats(rendered, space: Renderer.outputSpace).map { $0 * 255 }
        for (i, scene) in saturated.enumerated() {
            let swift = recipe.apply(to: scene, model: edit.model)
            let swiftCodes = SIMD3((0..<3).map { Fixtures.encode(swift[$0]) * 255 })
            // Same tolerance as FilmModelTests' GPU agreement: the kernel runs in float.
            let gap = simd_reduce_max(simd_abs(gpu[i] - swiftCodes))
            #expect(gap <= 0.6, "scene \(i) \(scene): GPU \(gpu[i]) vs Swift \(swiftCodes)")
        }
    }
}

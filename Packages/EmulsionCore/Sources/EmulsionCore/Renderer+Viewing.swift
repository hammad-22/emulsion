import CoreImage
import simd

extension Renderer {
    /// Long edge of the small print the frame mean is measured on, in pixels: one size for every render, so a preview and
    /// its export get the same flare.
    static let frameMeanLongEdge: CGFloat = 128

    /// `model` with its flare set for the picture `scene` prints under `a`. Only scene light is measured: a finished photo
    /// would no longer come back unedited, and a viewfinder's flare would change from frame to frame, so both keep
    /// `FilmStock.Viewing.nominalFrameMean`.
    func settingFlare(of model: FilmModel, for scene: CIImage, contract: InputContract, _ a: Adjustments) throws -> FilmModel {
        guard model.viewing.flareSceneMean > 0 else { return model }
        switch contract {
        case .sceneReferred, .nominalScene: return model.viewed(atFrameMean: try printedFrameMean(of: scene, a, on: model))
        case .displayReferred, .previewEstimate: return model
        }
    }

    /// Mean luminance of `scene`'s print before viewing, halation left out (it moves light more than it adds any).
    func printedFrameMean(of scene: CIImage, _ a: Adjustments, on model: FilmModel) throws -> Double {
        let film = model.viewed(under: FilmStock.Viewing())
        let scale = min(1, Self.frameMeanLongEdge / max(scene.extent.width, scene.extent.height))
        let small = scale < 1 ? scene.lanczosScaled(by: scale) : scene
        let print =
            film.isMonochrome
            ? try kernels.monochromePrint(small, on: film, a)
            : try kernels.run(kernels.printing(on: film).filmSystemPlain, small.extent, [small] + a.filmArguments(on: film))
        defer { context.clearCaches() }
        let sum = try context.floats(of: print, in: small.extent.integral, colorSpace: Self.linearOutputSpace)
            .reduce(SIMD4<Double>.zero) { $0 + SIMD4<Double>($1) }
        guard sum.w > 0 else { return 0 }
        return dot(SIMD3(sum.x, sum.y, sum.z), FilmModel.p3Luminance) / sum.w
    }

    private static let linearOutputSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
}

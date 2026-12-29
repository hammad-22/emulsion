import CoreImage
import CoreImage.CIFilterBuiltins
import simd

extension Renderer {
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

    /// Mean luminance of `scene`'s print before viewing, halation left out (it moves light more than it adds any). The
    /// print is averaged, not the scene: averaged first, a lamp far over white would print as a large white patch.
    func printedFrameMean(of scene: CIImage, _ a: Adjustments, on model: FilmModel) throws -> Double {
        let film = model.viewed(under: FilmStock.Viewing())
        let print =
            film.isMonochrome
            ? try kernels.monochromePrint(scene, on: film, a)
            : try kernels.run(kernels.printing(on: film).filmSystemPlain, scene.extent, [scene] + a.filmArguments(on: film))
        let average = CIFilter.areaAverage()
        average.inputImage = print
        average.extent = scene.extent
        guard let mean = average.outputImage else { throw EmulsionError.renderFailed }
        let light = SIMD4<Double>(try context.floats(of: mean, in: mean.extent, colorSpace: Self.linearOutputSpace)[0])
        return light.w > 0 ? dot(SIMD3(light.x, light.y, light.z), FilmModel.p3Luminance) / light.w : 0
    }

    private static let linearOutputSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
}

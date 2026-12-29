import CoreImage
import Foundation
import simd

extension FilmModel {
    /// Where ISO 6846 measures a paper's exposure range: from this density above the blank paper…
    static let isoRangeLowDensity = 0.04
    /// …to this share of the paper's density range.
    static let isoRangeHighShare = 0.9

    /// The Richards curve's gamma (its center slope at shape 1) that gives `paper` its ISO range: the curve solved for the
    /// log exposure of both ends.
    static func printGamma(of paper: FilmStock.Monochrome.Paper) -> Double {
        func logit(_ share: Double) -> Double {
            let power = pow(share, paper.shape)
            return log(power / (1 - power))
        }
        let span = logit(isoRangeHighShare) - logit(isoRangeLowDensity / paper.densityRange)
        return paper.densityRange / 4 * span / (paper.isoRange / 100)
    }

    /// The black-and-white kernels' film arguments (`weights`, `curve`, `slopes`, `paper`), from the first of three equal
    /// channels, with the rating's printer light (log10) and the exposure (stops) folded in.
    func monochromeKernelArguments(rating: SIMD3<Double> = .zero, exposure: Double = 0) -> [CIVector] {
        precondition(isMonochrome, "color film prints with Kernels.printing(on:)")
        return [
            CIVector(sensitivity.rows[0], w: pow(2, exposure)),
            CIVector(
                x: negativeToeExposure.x, y: 1 / negativeToeWidth.x, z: negativeShoulderExposure.x, w: 1 / negativeShoulderWidth.x),
            CIVector(
                x: negativeGamma.x * negativeToeWidth.x, y: negativeGamma.x * negativeShoulderWidth.x,
                z: printerLights.x + rating.x, w: 4 * printGamma.x / printRange),
            viewing.changesNothing
                ? CIVector(x: printRange, y: 1 / printShape)
                : CIVector(x: printRange, y: 1 / printShape, z: viewing.flare(), w: viewing.surroundGamma),
        ]
    }
}

extension Adjustments {
    /// This edit without the controls that only change color, which black and white has no use for. The color mixer
    /// stays: it changes how light each color prints.
    var withoutColorControls: Adjustments {
        var a = self
        (a.warmth, a.tint, a.color, a.scanToning) = (0, 0, 0, 0)
        return a
    }
}

extension PrintGrainTuning {
    /// This grain on `model`: silver grain has no color.
    func onFilm(_ model: FilmModel) -> PrintGrainTuning {
        guard model.isMonochrome else { return self }
        var grain = self
        grain.colorHint = 0
        return grain
    }
}

extension Kernels {
    /// `scene` printed on the black-and-white film `model` (kernels `monochromeSystem`, and `monochromeSystemPlain` without
    /// halation, or their `Viewed` copies): its glow and the light it returns per unit of exposing light.
    func monochromePrint(
        _ scene: CIImage, on model: FilmModel, _ a: Adjustments, halation: (glow: CIImage, returned: Double)? = nil
    ) throws -> CIImage {
        let arguments = model.monochromeKernelArguments(
            rating: model.ratingPrinterLights(stops: a.ratingStops), exposure: a.exposure + a.ratingStops)
        let print = model.viewing.changesNothing ? monochromePrint : try viewed.monochromePrint()
        guard let halation else { return try run(print.plain, scene.extent, [scene] + arguments) }
        return try run(print.halated, scene.extent, [scene, halation.glow] + arguments + [halation.returned])
    }
}

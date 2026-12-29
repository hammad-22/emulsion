import CoreImage
import simd

extension FilmModel {
    /// Kernel arguments for `filmSystem`, with user printer lights (log10), exposure (stops) and
    /// saturation folded in (the ABI is documented above `filmRender` in Emulsion.ci.metal). Gamma
    /// and the widths are folded into the printing-density rows and the widths passed as
    /// reciprocals, so the kernel computes printingDensity · negativeDyeAmount without dividing. The
    /// film kernels take the scene and glow samplers before these and, after them,
    /// `relativeArguments` (the relative kernels only) and `Halation.kernelArguments(for: self, …)`.
    func kernelArguments(lights: SIMD3<Double> = .zero, exposure: Double = 0, saturation: Double = 1) -> [CIVector] {
        let total = printerLights + lights
        let toeRows = printingDensity * simd_double3x3(diagonal: negativeGamma * negativeToeWidth)
        let shoulderRows = printingDensity * simd_double3x3(diagonal: negativeGamma * negativeShoulderWidth)
        let toeRate = 1 / negativeToeWidth
        let shoulderRate = 1 / negativeShoulderWidth
        return CIVector.rows(of: sensitivity) + [
            CIVector(negativeToeExposure, w: exposure),
            CIVector(toeRate, w: 0),
            CIVector(negativeShoulderExposure, w: 0),
            CIVector(shoulderRate, w: 0),
        ] + CIVector.rows(of: toeRows) + CIVector.rows(of: shoulderRows)
            + (paper?.kernelArguments(lights: total, saturation: saturation, retention: highlightChromaRetention)
                ?? [
                    CIVector(printGamma, w: printRange),
                    CIVector(x: printDmin, y: printShape, z: saturation, w: highlightChromaRetention),
                    CIVector(total, w: 0),
                ] + CIVector.rows(of: printDyes))
    }

    /// Kernel arguments for `displayToScene`: the zero-edit film, the soft ends and the rows of
    /// the inverse layer sensitivity.
    func displayToSceneArguments() -> [CIVector] {
        kernelArguments() + [softEnds.vector] + inverseSensitivityRows
    }

    /// The rows of the inverse layer sensitivity, which carry a change of layer exposure back to light.
    var inverseSensitivityRows: [CIVector] { CIVector.rows(of: inverseSensitivity) }

    /// The arguments the relative kernels take after `kernelArguments`: the soft ends and the
    /// calibrated printer lights the zero-edit print is made with.
    var relativeArguments: [CIVector] { [softEnds.vector, CIVector(printerLights, w: 0)] }
}

extension FilmModel.Paper {
    /// The print's kernel arguments (`prt`, `misc`, `lights`, `d0`…`d2`) for the `<kernel>Paper` kernels.
    fileprivate func kernelArguments(lights: SIMD3<Double>, saturation: Double, retention: Double) -> [CIVector] {
        [
            CIVector(slope, w: inverseShape.x),
            CIVector(x: inverseShape.y, y: inverseShape.z, z: saturation, w: retention),
            CIVector(lights, w: surfaceReflectance),
        ] + CIVector.rows(of: density, w: baseReflectance)
    }
}

extension Adjustments {
    /// The film kernels' arguments for this edit, clamped: its stock, with the rating folded into the exposure and
    /// printer lights.
    var filmArguments: [CIVector] {
        model.kernelArguments(
            lights: printerLights + model.ratingPrinterLights(stops: ratingStops), exposure: exposure + ratingStops,
            saturation: printSaturation)
    }
}

extension FilmModel.SoftEnds {
    /// (kneeHigh, a, kneeLow, b), the kernels' `ends`.
    var vector: CIVector { CIVector(x: kneeHigh, y: a, z: kneeLow, w: b) }
}

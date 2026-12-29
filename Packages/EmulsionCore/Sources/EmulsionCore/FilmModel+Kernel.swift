import CoreImage
import simd

extension FilmModel {
    /// Kernel arguments for `filmSystem`, with user printer lights and the rating's (log10), exposure (stops) and
    /// saturation folded in (the ABI is documented above `filmRender` in Emulsion.ci.metal). Gamma
    /// and the widths are folded into the printing-density rows and the widths passed as
    /// reciprocals, so the kernel computes printingDensity · negativeDyeAmount without dividing. The
    /// film kernels take the scene and glow samplers before these and, after them,
    /// `relativeArguments` (the relative kernels only) and `Halation.kernelArguments(for: self, …)`.
    /// Black-and-white film has its own kernels and arguments (`monochromeKernelArguments`).
    func kernelArguments(
        lights: SIMD3<Double> = .zero, rating: SIMD3<Double> = .zero, exposure: Double = 0, saturation: Double = 1
    ) -> [CIVector] {
        precondition(!isMonochrome, "black-and-white film prints with Kernels.monochromePrint")
        let untimed = printerLights + rating
        let total = untimed + lights
        let layers = CIVector.rows(of: sensitivity, w: SIMD3(viewing.flare(), viewing.surroundGamma, 0))
        if let slide {
            return layers
                + slide.kernelArguments(
                    lights: total, untimed: untimed, exposure: exposure, saturation: saturation,
                    retention: highlightChromaRetention)
        }
        let toeRows = printingDensity * simd_double3x3(diagonal: negativeGamma * negativeToeWidth)
        let shoulderRows = printingDensity * simd_double3x3(diagonal: negativeGamma * negativeShoulderWidth)
        let toeRate = 1 / negativeToeWidth
        let shoulderRate = 1 / negativeShoulderWidth
        return layers + [
            CIVector(negativeToeExposure, w: exposure),
            CIVector(toeRate, w: untimed.x),
            CIVector(negativeShoulderExposure, w: untimed.y),
            CIVector(shoulderRate, w: untimed.z),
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

extension FilmModel.Slide {
    /// The arguments of the `<kernel>Slide` kernels from `toe` on, then the wavelengths, four at a time.
    fileprivate func kernelArguments(
        lights: SIMD3<Double>, untimed: SIMD3<Double>, exposure: Double, saturation: Double, retention: Double
    ) -> [CIVector] {
        let unused = CIVector(SIMD3<Double>.zero, w: 0)
        let film = [
            CIVector(highlightExposure, w: exposure), CIVector(1 / highlightWidth, w: untimed.x),
            CIVector(shadowExposure, w: untimed.y), CIVector(1 / shadowWidth, w: untimed.z),
            CIVector(gamma * highlightWidth, w: 0), unused, unused,
            CIVector(gamma * shadowWidth, w: 0), unused, unused,
            unused, CIVector(x: 0, y: 0, z: saturation, w: retention),
            CIVector(lights, w: 0), unused, unused, unused,
        ]
        let exponents = dyeDensity.map { -M_LN10 * $0 }
        let bands = stride(from: 0, to: light.count, by: 4).flatMap { first in
            [exponents, light].flatMap { values in
                (0..<3).map { c in CIVector(SIMD4((0..<4).map { values[first + $0][c] })) }
            }
        }
        return film + bands
    }
}

extension Adjustments {
    /// The film kernels' arguments for this edit, clamped, on `model`, with the rating folded into the exposure and
    /// printer lights.
    func filmArguments(on model: FilmModel) -> [CIVector] {
        model.kernelArguments(
            lights: printerLights, rating: model.ratingPrinterLights(stops: ratingStops), exposure: exposure + ratingStops,
            saturation: printSaturation)
    }
}

extension FilmModel.SoftEnds {
    /// (kneeHigh, a, kneeLow, b), the kernels' `ends`.
    var vector: CIVector { CIVector(x: kneeHigh, y: a, z: kneeLow, w: b) }
}

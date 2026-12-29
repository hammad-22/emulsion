import Foundation
import simd

extension FilmModel {
    /// A reflection print stage in place of the print film's (kernel `printedLight` under REFLECTION_PRINT).
    struct Paper: Sendable, Equatable {
        /// gamma/range per dye.
        let slope: SIMD3<Double>
        let inverseShape: SIMD3<Double>
        /// Single-pass density per full range of each dye.
        let density: simd_double3x3
        let baseReflectance: SIMD3<Double>
        let surfaceReflectance: Double
        /// Reflectance of undyed paper, which displays as white.
        let white: SIMD3<Double>

        init(_ paper: FilmStock.Reflection) {
            slope = paper.gamma / paper.dyeRange
            inverseShape = 1 / paper.shape
            density = paper.dyeDensity * simd_double3x3(diagonal: paper.dyeRange)
            baseReflectance = paper.baseReflectance
            surfaceReflectance = paper.surfaceReflectance
            white = Self.reflectance(singlePassDensity: .zero, base: paper.baseReflectance, surface: paper.surfaceReflectance)
        }

        /// log10 print exposure → display-linear print, paper white at 1.
        func printed(logExposure logP: SIMD3<Double>) -> SIMD3<Double> {
            let dye = SIMD3((0..<3).map { pow(FilmModel.logistic(4 * slope[$0] * logP[$0]), inverseShape[$0]) })
            return Self.reflectance(singlePassDensity: density * dye, base: baseReflectance, surface: surfaceReflectance) / white
        }

        private static func reflectance(singlePassDensity: SIMD3<Double>, base: SIMD3<Double>, surface: Double) -> SIMD3<Double> {
            SIMD3(
                (0..<3).map {
                    PaperOptics.reflectance(
                        singlePassDensity: singlePassDensity[$0], baseReflectance: base[$0], surfaceReflectance: surface)
                })
        }
    }
}

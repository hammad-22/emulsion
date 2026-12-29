import Foundation

/// A paper's base and dyes: single-pass density Σ c_k·ε_k(λ), read by reflection (docs/CONSTANTS.md, "PaperDyeSet").
struct PaperDyeSet: Sendable, Equatable {
    let reflection: PaperReflection
    let baseReflectance: [Double]
    /// Single-pass ε_k(λ), peak 1 in a report: cyan, magenta, yellow, on the responsivities' grid.
    let dyes: [[Double]]

    func densitometer(_ responsivities: SpectralResponsivities) -> Densitometer {
        Densitometer(dyeSet: self, responsivities: responsivities)
    }

    struct Densitometer: Sendable {
        let dyeSet: PaperDyeSet
        let responsivities: SpectralResponsivities
        /// Reflection density of the undyed paper per channel (red, green, blue).
        let minimumDensities: [Double]

        init(dyeSet: PaperDyeSet, responsivities: SpectralResponsivities) {
            self.dyeSet = dyeSet
            self.responsivities = responsivities
            minimumDensities = Self.read(dyeSet, responsivities, [0, 0, 0]).densities
        }

        func densities(_ amounts: [Double]) -> [Double] { Self.read(dyeSet, responsivities, amounts).densities }

        func jacobian(_ amounts: [Double]) -> [[Double]] { Self.read(dyeSet, responsivities, amounts).jacobian }

        func densityAboveMinimum(_ amounts: [Double]) -> [Double] { zip(densities(amounts), minimumDensities).map { $0 - $1 } }

        func amounts(forDensityAboveMinimum target: [Double], from start: [Double]) throws -> [Double] {
            let surface = dyeSet.reflection.surfaceReflectance
            if let density = zip(target, minimumDensities).map({ $0 + $1 }).max(), pow(10, -density) <= surface {
                throw PaperPrintError.densityOutOfReach(density, surfaceReflectance: surface)
            }
            return try DyeAmountSolver.solve(target: target, from: start) { amounts in
                let reading = Self.read(dyeSet, responsivities, amounts)
                return (zip(reading.densities, minimumDensities).map { $0 - $1 }, reading.jacobian)
            }
        }

        /// ∂D_i/∂c_k = −Σ Π_i (dR/dd) ε_k / (ln 10 · Σ Π_i R). Rows are channels, columns dyes.
        private static func read(_ dyeSet: PaperDyeSet, _ responsivities: SpectralResponsivities, _ amounts: [Double])
            -> (densities: [Double], jacobian: [[Double]])
        {
            let responses = dyeSet.baseReflectance.indices.map { i in
                dyeSet.reflection.response(
                    singlePassDensity: zip(amounts, dyeSet.dyes).reduce(0) { $0 + $1.0 * $1.1[i] },
                    baseReflectance: dyeSet.baseReflectance[i])
            }
            let reflectances = responses.map(\.reflectance)
            let slopes = responses.map(\.slope)
            var densities: [Double] = []
            var jacobian: [[Double]] = []
            for weights in responsivities.channels {
                let light = weights.dot(reflectances)
                densities.append(-log10(light / weights.reduce(0, +)))
                let weightedSlopes = zip(weights, slopes).map { $0 * $1 }
                jacobian.append(dyeSet.dyes.map { -weightedSlopes.dot($0) / (M_LN10 * light) })
            }
            return (densities, jacobian)
        }
    }
}

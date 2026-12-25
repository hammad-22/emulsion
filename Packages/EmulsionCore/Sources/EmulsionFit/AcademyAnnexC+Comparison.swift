extension AcademyAnnexC.Transform {
    /// How far the digitized dye set's APD lies from Annex C's measured transform (MOV-217). Aggregates only: per-entry
    /// deltas or per-sample residuals, next to the report's fitted matrices, would give the Annex C values away.
    struct Comparison: Codable, Sendable, Equatable {
        /// The report's Status M fit compared entry by entry.
        let fittedModel: String
        /// Over the nine entries of fitted M − Annex C M.
        let maxAbsMatrixDelta: Double
        let rmsMatrixDelta: Double
        /// The dye set's own total APD − Annex C's APD from the same total Status M, in D.
        let spectral: ResidualPair
        /// The fitted conversion's total APD − Annex C's APD, in D.
        let fitted: ResidualPair
    }

    struct ResidualPair: Codable, Sendable, Equatable {
        let neutralScale: PrintingDensityConversion.Residuals
        let lattice: PrintingDensityConversion.Residuals
    }

    /// The points hold densities above minimum; the minimums turn them into the total densities Annex C is defined on.
    func compare(
        _ fitted: PrintingDensityConversion, statusMMinimum: [Double], printingDensityMinimum: [Double],
        neutralScale: [PrintingDensityConversion.Point], lattice: [PrintingDensityConversion.Point]
    ) -> Comparison {
        let matrixDeltas = zip(fitted.matrix, matrix).flatMap { zip($0, $1).map { $0 - $1 } }
        func residuals(_ aboveMinimum: (PrintingDensityConversion.Point) -> [Double]) -> ResidualPair {
            func on(_ points: [PrintingDensityConversion.Point]) -> PrintingDensityConversion.Residuals {
                PrintingDensityConversion.Residuals(
                    perPoint: points.map { point in
                        let reference = printingDensity(statusM: zip(statusMMinimum, point.statusM).map(+))
                        return zip(zip(printingDensityMinimum, aboveMinimum(point)).map(+), reference).map { $0 - $1 }
                    })
            }
            return ResidualPair(neutralScale: on(neutralScale), lattice: on(lattice))
        }
        return Comparison(
            fittedModel: fitted.formula, maxAbsMatrixDelta: matrixDeltas.maxAbs, rmsMatrixDelta: matrixDeltas.rms,
            spectral: residuals(\.printingDensity), fitted: residuals(fitted.printingDensity))
    }
}

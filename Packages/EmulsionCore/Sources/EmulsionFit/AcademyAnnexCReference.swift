import Foundation

/// Measured Status M → Academy Printing Density (APD) affine transforms from Academy S-2008-002 v1.1 Annex C
/// (97-patch ARRILASER spectrophotometry; numerical compliance values referenced under AMPAS IP covenant, MOV-217).
struct AcademyAnnexCReference: Codable, Sendable, Equatable {
    struct Comparison: Codable, Sendable, Equatable {
        let reference: AcademyAnnexCReference
        let fittedModel: String
        /// Fitted 3×3 matrix minus Annex C measured matrix (rows: APD R, G, B; columns: Status M R, G, B).
        let matrixDeltas: [[Double]]
        let maxAbsMatrixDelta: Double
        /// Per-channel diagonal slope delta: fitted[c][c] − reference[c][c] (R, G, B).
        let diagonalSlopeDeltas: [Double]
        /// Residuals of the fitted affine transform (`apdMin + M_fit·SM_above + b_fit`) against Annex C (`M_ref·SM_total + b_ref`).
        let fittedNeutralScaleTotal: PrintingDensityConversion.Residuals
        let fittedLatticeTotal: PrintingDensityConversion.Residuals
        /// Residuals of the reconstructed spectral APD (`apdMin + APD_above`) against Annex C (`M_ref·SM_total + b_ref`).
        let spectralNeutralScaleTotal: PrintingDensityConversion.Residuals
        let spectralLatticeTotal: PrintingDensityConversion.Residuals
    }

    let stock: String
    let source: String
    /// Rows: total APD R, G, B. Columns: total Status M R, G, B.
    let matrix: [[Double]]
    /// Additive offset b in `APD_total = M · SM_total + b` (R, G, B).
    let offset: [Double]

    /// Published S-2008-002 v1.1 Annex C transforms for VISION3 250D (5207) and 500T (5219).
    static let kodak5207 = AcademyAnnexCReference(
        stock: "kodak-vision3-250d-5207",
        source: "Academy S-2008-002 v1.1 Annex C (97-patch ARRILASER spectrophotometry)",
        matrix: [
            [1.087370, -0.008372, 0.001454],
            [-0.010327, 1.022765, 0.017075],
            [-0.007220, 0.028536, 0.955400],
        ],
        offset: [-0.015931, -0.032591, 0.012734]
    )

    static let kodak5219 = AcademyAnnexCReference(
        stock: "kodak-vision3-500t-5219",
        source: "Academy S-2008-002 v1.1 Annex C (97-patch ARRILASER spectrophotometry)",
        matrix: [
            [1.100481, -0.017433, -0.000160],
            [-0.005245, 1.021893, 0.009767],
            [-0.008288, 0.028113, 0.957600],
        ],
        offset: [-0.046520, -0.025677, 0.010549]
    )

    static func reference(forStock stockID: String) -> AcademyAnnexCReference? {
        switch stockID {
        case kodak5207.stock: kodak5207
        case kodak5219.stock: kodak5219
        default: nil
        }
    }

    func compare(
        against fitted: PrintingDensityConversion,
        statusMMinimum: [Double],
        apdMinimum: [Double],
        neutralScale: [PrintingDensityConversion.Point],
        lattice: [PrintingDensityConversion.Point]
    ) -> Comparison {
        let deltas = zip(fitted.matrix, matrix).map { fittedRow, refRow in
            zip(fittedRow, refRow).map { $0 - $1 }
        }
        let maxAbsDelta = deltas.flatMap { $0 }.maxAbs
        let diagonalDeltas = (0..<3).map { deltas[$0][$0] }
        let fittedOffset = fitted.offset ?? [0, 0, 0]

        func fittedTotalResiduals(_ points: [PrintingDensityConversion.Point]) -> PrintingDensityConversion.Residuals {
            let perChannel = (0..<3).map { channel in
                points.map { point in
                    let totalSM = zip(statusMMinimum, point.statusM).map(+)
                    let annexCPredicted = matrix[channel].dot(totalSM) + offset[channel]
                    let fittedPredicted = apdMinimum[channel] + fitted.matrix[channel].dot(point.statusM) + fittedOffset[channel]
                    return fittedPredicted - annexCPredicted
                }
            }
            return PrintingDensityConversion.Residuals(
                sampleCount: points.count, rms: perChannel.map(\.rms), maxAbs: perChannel.map(\.maxAbs)
            )
        }

        func spectralTotalResiduals(_ points: [PrintingDensityConversion.Point]) -> PrintingDensityConversion.Residuals {
            let perChannel = (0..<3).map { channel in
                points.map { point in
                    let totalSM = zip(statusMMinimum, point.statusM).map(+)
                    let annexCPredicted = matrix[channel].dot(totalSM) + offset[channel]
                    let spectralTotalAPD = apdMinimum[channel] + point.printingDensity[channel]
                    return spectralTotalAPD - annexCPredicted
                }
            }
            return PrintingDensityConversion.Residuals(
                sampleCount: points.count, rms: perChannel.map(\.rms), maxAbs: perChannel.map(\.maxAbs)
            )
        }

        return Comparison(
            reference: self,
            fittedModel: fitted.formula,
            matrixDeltas: deltas,
            maxAbsMatrixDelta: maxAbsDelta,
            diagonalSlopeDeltas: diagonalDeltas,
            fittedNeutralScaleTotal: fittedTotalResiduals(neutralScale),
            fittedLatticeTotal: fittedTotalResiduals(lattice),
            spectralNeutralScaleTotal: spectralTotalResiduals(neutralScale),
            spectralLatticeTotal: spectralTotalResiduals(lattice)
        )
    }
}

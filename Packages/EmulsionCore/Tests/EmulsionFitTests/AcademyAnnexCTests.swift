import Foundation
import Testing

@testable import EmulsionFit

@Suite("Academy S-2008-002 Annex C cross-check (MOV-217)")
struct AcademyAnnexCTests {
    @Test("Reference lookup returns 5207 and 5219 and nil for stocks without an Annex C table")
    func referenceLookup() {
        #expect(AcademyAnnexCReference.reference(forStock: "kodak-vision3-250d-5207") == .kodak5207)
        #expect(AcademyAnnexCReference.reference(forStock: "kodak-vision3-500t-5219") == .kodak5219)
        #expect(AcademyAnnexCReference.reference(forStock: "kodak-vision3-50d-5203") == nil)
    }

    @Test("Synthetic total-density points generated from Annex C produce zero total residuals and exact matrix deltas")
    func syntheticAnnexCRecovery() throws {
        let ref = AcademyAnnexCReference.kodak5207
        let smMin = [0.21, 0.55, 0.85]
        let apdMin = (0..<3).map { c in ref.matrix[c].dot(smMin) + ref.offset[c] }

        func makePoint(smAbove: [Double]) -> PrintingDensityConversion.Point {
            let totalSM = zip(smMin, smAbove).map(+)
            let totalAPD = (0..<3).map { c in ref.matrix[c].dot(totalSM) + ref.offset[c] }
            let apdAbove = zip(totalAPD, apdMin).map(-)
            return PrintingDensityConversion.Point(dyeAmounts: smAbove, statusM: smAbove, printingDensity: apdAbove)
        }

        let neutral = (0...10).map { i in
            let v = Double(i) * 0.15
            return makePoint(smAbove: [v, v, v])
        }
        let lattice = [0.0, 0.5, 1.0].flatMap { r in
            [0.0, 0.5, 1.0].flatMap { g in
                [0.0, 0.5, 1.0].map { b in makePoint(smAbove: [r, g, b]) }
            }
        }

        let fitted = try PrintingDensityConversion.fit(.statusMWithOffset, neutralScale: neutral, lattice: lattice)
        let comparison = ref.compare(
            against: fitted, statusMMinimum: smMin, apdMinimum: apdMin, neutralScale: neutral, lattice: lattice
        )

        #expect(comparison.maxAbsMatrixDelta < 1e-12)
        #expect(comparison.diagonalSlopeDeltas.allSatisfy { abs($0) < 1e-12 })
        #expect(comparison.fittedNeutralScaleTotal.maxAbs.allSatisfy { $0 < 1e-12 })
        #expect(comparison.fittedLatticeTotal.maxAbs.allSatisfy { $0 < 1e-12 })
        #expect(comparison.spectralNeutralScaleTotal.maxAbs.allSatisfy { $0 < 1e-12 })
        #expect(comparison.spectralLatticeTotal.maxAbs.allSatisfy { $0 < 1e-12 })

        // Verify that a 0.1 D systematic offset shift in the fitted conversion is directly surfaced.
        let shifted = PrintingDensityConversion(
            model: fitted.model,
            fittedOn: fitted.fittedOn,
            neutralScaleWeight: fitted.neutralScaleWeight,
            matrix: fitted.matrix,
            offset: (fitted.offset ?? [0, 0, 0]).map { $0 + 0.1 },
            neutralScale: fitted.neutralScale,
            lattice: fitted.lattice
        )
        let shiftedComparison = ref.compare(
            against: shifted, statusMMinimum: smMin, apdMinimum: apdMin, neutralScale: neutral, lattice: lattice
        )
        #expect(shiftedComparison.fittedNeutralScaleTotal.rms.allSatisfy { abs($0 - 0.1) < 1e-12 })
        #expect(shiftedComparison.fittedLatticeTotal.rms.allSatisfy { abs($0 - 0.1) < 1e-12 })
    }

    @Test(
        "Digitized VISION3 250D and 500T Status M → APD conversions agree closely with Annex C spectrophotometry",
        .enabled(if: DyeSetDataTests.standardsAvailable),
        arguments: ["kodak-vision3-250d-5207", "kodak-vision3-500t-5219"]
    )
    func digitizedStocksMatchAnnexCWhenLocalDataPresent(stockID: String) throws {
        guard StockDataTests.presentStocks.contains(stockID) else { return }
        let standards = try StandardsTables.load(from: DyeSetDataTests.standardsDirectory)
        let stock = try StockDataTests.load(stockID)
        let report = try NegativeDyeSetReport.making(stock, standards: standards, tool: "test")
        let comparison = try #require(report.academyAnnexCComparison)

        #expect(comparison.maxAbsMatrixDelta < 0.03, "\(stockID) maxAbsMatrixDelta=\(comparison.maxAbsMatrixDelta)")
        #expect(
            comparison.fittedNeutralScaleTotal.rms.allSatisfy { $0 < 0.03 },
            "\(stockID) fitted neutral RMS=\(comparison.fittedNeutralScaleTotal.rms)"
        )
        #expect(
            comparison.spectralNeutralScaleTotal.rms.allSatisfy { $0 < 0.03 },
            "\(stockID) spectral neutral RMS=\(comparison.spectralNeutralScaleTotal.rms)"
        )
        let markdown = NegativeDyeSetSummary.text(report)
        #expect(markdown.contains("Academy S-2008-002 Annex C cross-check"))
    }
}

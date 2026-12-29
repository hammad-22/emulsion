import Foundation

/// Constrained composite-dye reconstruction for still C-41 negative datasheets (MOV-220).
///
/// Still C-41 datasheets publish only composite `midscale_neutral` and `minimum_density` spectra rather than
/// separated C/M/Y dye curves. This reconstructs a working `NegativeDyeSet` by fitting non-negative dye amounts
/// and bounded wavelength shifts of a separated-dye camera-negative prior (e.g., VISION3 ECN-2 net dyes) against
/// the target stock's `midscale_neutral − minimum_density` spectrum, reporting full spectral residuals and provenance.
enum CompositeDyeReconstruction {
    /// Default maximum per-dye wavelength shift (nm) allowed when adapting a separated-dye prior to a C-41 stock.
    static let defaultMaxWavelengthShiftNm = 15.0
    /// Twice the six fitted parameters (three amounts, three shifts); with fewer, a small residual proves nothing.
    static let minimumFitWavelengths = 12
    /// Base fine pattern-search step schedule (nm) for deterministic bounded refinement of dye wavelength shifts.
    private static let baseRefinementStepsNm = [4.0, 2.0, 1.0, 0.5, 0.2, 0.05]
    /// Minimum coordinate-descent pass cap per step size so large bounds can always reach their edges.
    private static let minimumPassesPerStep = 20

    struct DyePrior: Sendable, Equatable {
        let stock: String
        /// Peak-normalized net dye curves in `NegativeDyeSet.Dye` order: cyan, magenta, yellow.
        let dyes: [DigitizedCurve]

        init(stock: DigitizedStock) throws(DyeSetError) {
            guard stock.manifest.filmType == .cameraNegative else {
                throw .notACameraNegative(stock.id)
            }
            try self.init(chart: stock.spectralDyeDensity, stock: stock.id)
        }

        init(chart: DigitizedChart, stock: String) throws(DyeSetError) {
            var curves: [DigitizedCurve] = []
            for dye in NegativeDyeSet.Dye.allCases {
                guard let curve = chart.curve(named: dye.rawValue) else {
                    throw .missingCurve(stock: stock, curve: dye.rawValue)
                }
                curves.append(curve)
            }
            try self.init(stock: stock, dyes: curves)
        }

        init(stock: String, dyes: [DigitizedCurve]) throws(DyeSetError) {
            guard dyes.count == NegativeDyeSet.Dye.allCases.count else {
                throw .missingCurve(stock: stock, curve: "cyan, magenta and yellow")
            }
            for (dye, curve) in zip(NegativeDyeSet.Dye.allCases, dyes) {
                guard !curve.x.isEmpty, curve.x.count == curve.y.count,
                    curve.x.allSatisfy(\.isFinite), curve.y.allSatisfy(\.isFinite),
                    zip(curve.x, curve.x.dropFirst()).allSatisfy({ $0 < $1 })
                else {
                    throw .missingCurve(stock: stock, curve: dye.rawValue)
                }
            }
            self.stock = stock
            self.dyes = dyes
        }

        /// Where every dye is traced whatever its shift within the limit, so no fitted sample rests on a held end value.
        func isTraced(at wavelength: Double, shiftLimit: Double) -> Bool {
            dyes.allSatisfy { curve in
                guard let first = curve.x.first, let last = curve.x.last else { return false }
                return wavelength - shiftLimit >= first && wavelength + shiftLimit <= last
            }
        }
    }

    struct Summary: Codable, Sendable, Equatable {
        let priorStock: String
        /// Fitted wavelength shifts (nm) applied to prior dyes in [cyan, magenta, yellow] order.
        let wavelengthShiftsNm: [Double]
        let maxAllowedShiftNm: Double
        /// Dyes whose shift stopped at the limit: the prior may not suit this stock, or the limit is too tight.
        let dyesAtShiftLimit: [NegativeDyeSet.Dye]
        /// Explicit provenance note flagging the CD-4 (C-41) vs separated-dye prior approximation.
        let provenanceNote: String
    }

    struct Result: Sendable, Equatable {
        let dyeSet: NegativeDyeSet
        let zeroEdgeDyeSet: NegativeDyeSet
        let midscale: NegativeDyeSetReport.Midscale
        let summary: Summary
    }

    /// True when `chart` has separated `cyan`, `magenta`, and `yellow` curves.
    static func hasSeparatedDyes(_ chart: DigitizedChart) -> Bool {
        NegativeDyeSet.Dye.allCases.allSatisfy { chart.curve(named: $0.rawValue) != nil }
    }

    static func reconstruct(
        chart: DigitizedChart,
        stock: String,
        prior: DyePrior,
        grid: [Double] = SpectralResponsivities.grid,
        maxWavelengthShiftNm: Double = defaultMaxWavelengthShiftNm
    ) throws(DyeSetError) -> Result {
        guard maxWavelengthShiftNm >= 0, maxWavelengthShiftNm.isFinite else {
            throw .invalidShiftLimit(maxWavelengthShiftNm)
        }
        let shiftLimit = maxWavelengthShiftNm == 0 ? 0.0 : maxWavelengthShiftNm
        guard let minCurve = chart.curve(named: DyeSumCheck.minimumDensity) else {
            throw .missingCurve(stock: stock, curve: DyeSumCheck.minimumDensity)
        }
        guard let neutralName = DyeSumCheck.neutrals.first(where: { chart.curve(named: $0) != nil }) else {
            throw .missingCurve(stock: stock, curve: DyeSumCheck.neutrals[0])
        }
        guard let aligned = chart.aligned([neutralName, DyeSumCheck.minimumDensity]) else {
            throw .noMidscaleOverlap(stock)
        }

        let kept = aligned.x.indices.filter { i in
            NegativeDyeSetReport.midscaleWavelengths.contains(aligned.x[i])
                && aligned.x[i].truncatingRemainder(dividingBy: NegativeDyeSetReport.midscaleWavelengthStep) == 0
                && prior.isTraced(at: aligned.x[i], shiftLimit: shiftLimit)
        }
        guard kept.count >= minimumFitWavelengths else {
            throw .tooFewFitWavelengths(stock: stock, count: kept.count, minimum: minimumFitWavelengths)
        }

        let midscaleWavelengths = kept.map { aligned.x[$0] }
        let targetNet = kept.map { i in aligned.columns[0][i] - aligned.columns[1][i] }

        func evaluate(_ shifts: [Double]) -> (amounts: [Double], residuals: [Double], sse: Double) {
            let columns = zip(prior.dyes, shifts).map { curve, shift in
                midscaleWavelengths.map { lambda in curve.value(at: lambda - shift, edge: .hold) }
            }
            let amounts = NormalEquations.solveNonNegativeLeastSquares(columns: columns, rhs: targetNet)
            let residuals = targetNet.indices.map { i in
                targetNet[i] - zip(amounts, columns).reduce(0.0) { $0 + $1.0 * $1.1[i] }
            }
            return (amounts, residuals, residuals.sumOfSquares)
        }

        var bestShifts = [0.0, 0.0, 0.0]
        var best = evaluate(bestShifts)

        if shiftLimit > 0 {
            let schedule = stepSchedule(for: shiftLimit)
            for step in schedule {
                let maxPasses = max(minimumPassesPerStep, Int(ceil(shiftLimit / step)) * 4)
                for _ in 0..<maxPasses {
                    var improved = false
                    for k in 0..<3 {
                        for direction in [-1.0, 1.0] {
                            let candidateShift = min(shiftLimit, max(-shiftLimit, bestShifts[k] + direction * step))
                            if candidateShift == bestShifts[k] { continue }
                            var trialShifts = bestShifts
                            trialShifts[k] = candidateShift
                            let trial = evaluate(trialShifts)
                            if trial.sse < best.sse {
                                bestShifts = trialShifts
                                best = trial
                                improved = true
                                break
                            }
                        }
                    }
                    if !improved { break }
                }
            }
        }

        let minGrid = minCurve.resampled(onto: grid, edge: .hold)
        let holdDyes = zip(prior.dyes, bestShifts).map { curve, shift in
            grid.map { lambda in curve.value(at: lambda - shift, edge: .hold) }
        }
        let zeroDyes = zip(prior.dyes, bestShifts).map { curve, shift in
            grid.map { lambda in curve.value(at: lambda - shift, edge: .zero) }
        }
        let dyeSet = NegativeDyeSet(wavelengths: grid, minimumDensity: minGrid, dyes: holdDyes)
        let zeroEdgeDyeSet = NegativeDyeSet(wavelengths: grid, minimumDensity: minGrid, dyes: zeroDyes)

        let rms = best.residuals.rms
        let maxAbs = best.residuals.maxAbs
        let wavelengthOfMax =
            best.residuals.indices.max { abs(best.residuals[$0]) < abs(best.residuals[$1]) }.map { midscaleWavelengths[$0] } ?? .nan
        let midscale = NegativeDyeSetReport.Midscale(
            wavelengths: midscaleWavelengths,
            amounts: best.amounts,
            rms: rms,
            maxAbsResidual: maxAbs,
            wavelengthOfMax: wavelengthOfMax,
            targetMaxResidual: DyeSumCheck.targetMaxResidual,
            meetsTarget: maxAbs <= DyeSumCheck.targetMaxResidual
        )

        let shiftsText = String(format: "C %+.2f nm, M %+.2f nm, Y %+.2f nm", bestShifts[0], bestShifts[1], bestShifts[2])
        let dyesAtShiftLimit =
            shiftLimit > 0 ? zip(NegativeDyeSet.Dye.allCases, bestShifts).filter { abs($0.1) >= shiftLimit }.map(\.0) : []
        let limitNote =
            dyesAtShiftLimit.isEmpty
            ? "" : " At the shift limit, so not a free fit: \(dyesAtShiftLimit.map(\.rawValue).joined(separator: ", "))."
        let provenanceNote =
            "Composite C-41 dye reconstruction (MOV-220): target datasheet publishes only Midscale Neutral and Minimum Density "
            + "(no separated C/M/Y dye curves). Reconstructed using separated-dye camera-negative prior \(prior.stock) "
            + "approximating still C-41 (CD-4) image dyes with bounded wavelength shifts (\(shiftsText); "
            + String(
                format: "limit ±%.1f nm). Midscale Neutral fit: RMS %.4f D, max |r| %.4f D at %.0f nm.",
                shiftLimit, rms, maxAbs, wavelengthOfMax)
            + limitNote

        let summary = Summary(
            priorStock: prior.stock,
            wavelengthShiftsNm: bestShifts,
            maxAllowedShiftNm: shiftLimit,
            dyesAtShiftLimit: dyesAtShiftLimit,
            provenanceNote: provenanceNote
        )
        return Result(dyeSet: dyeSet, zeroEdgeDyeSet: zeroEdgeDyeSet, midscale: midscale, summary: summary)
    }

    /// Builds a coarse-to-fine step schedule that scales up for large shift limits and down for tiny ones.
    private static func stepSchedule(for shiftLimit: Double) -> [Double] {
        var coarse: [Double] = []
        var step = shiftLimit * 0.5
        while step > (baseRefinementStepsNm.first ?? 4.0) * 1.5 {
            coarse.append(step)
            step *= 0.5
        }
        let fine = baseRefinementStepsNm.filter { $0 <= shiftLimit }
        let combined = coarse + fine
        return combined.isEmpty ? [shiftLimit, shiftLimit * 0.25] : combined
    }
}

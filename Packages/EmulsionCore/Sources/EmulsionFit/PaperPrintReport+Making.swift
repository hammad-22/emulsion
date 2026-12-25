import Foundation

extension PaperPrintReport {
    /// The negative printed on the paper: its dye set, neutral scale and cinema conversion.
    typealias Negative = (report: NegativeDyeSetReport, reconstruction: NegativeDyeSetReport.Reconstruction)

    /// - Parameter dyeCurves: nil picks the reading that best rebuilds the sheet's neutral.
    static func making(
        _ paper: DigitizedStock, negative: Negative, statusA: StandardsTables.StatusA, statusM: SpectralResponsivities,
        reflection: PaperReflection, dyeCurves: PaperDyeCurves?, tool: String
    ) throws -> PaperPrintReport {
        guard paper.manifest.filmType == .reflectionPaper else { throw PaperPrintError.notAReflectionPaper(paper.id) }
        let responsivities = statusA.responsivities
        guard let characteristic = paper.characteristic.aligned(SpectralResponsivities.Channel.allCases.map(\.rawValue)),
            !characteristic.x.isEmpty
        else { throw PaperPrintError.missingCurve(stock: paper.id, curve: "characteristic red, green and blue") }
        // From the whole curves: a channel's toe can lie outside the exposures all three share.
        let lowest = SpectralResponsivities.Channel.allCases.map { paper.characteristic.curve(named: $0.rawValue)?.y.min() ?? 0 }

        let base = try baseCurve(minimumDensities: lowest, statusA: responsivities, reflection: reflection)
        let checks = neutralChecks(paper.spectralDyeDensity, base: base, reflection: reflection)
        let checked = choice(from: checks)
        let reading = dyeCurves ?? checked.reading
        let dyeSet = try makeDyeSet(paper, reading: reading, base: base, reflection: reflection, grid: responsivities.wavelengths)
        let densitometer = dyeSet.densitometer(responsivities)

        let scale = try neutralScale(characteristic, lowest: lowest, densitometer: densitometer)
        let curves = try NegativeDyeSet.Dye.allCases.enumerated().map { k, dye in
            let curve = DigitizedCurve(name: dye.rawValue, x: scale.map(\.logExposure), y: scale.map { $0.dyeAmounts[k] })
            guard let fit = PaperCurveFit.fitting(dye, curve) else {
                throw PaperPrintError.noStraightLine(stock: paper.id, dye: dye.rawValue)
            }
            return fit
        }
        let fitted = scale.map { sample in
            zip(densitometer.densities(curves.map { $0.amount(at: sample.logExposure) }), densitometer.minimumDensities).map { $0 - $1 }
        }

        return PaperPrintReport(
            tool: tool, paper: paper.id, source: paper.manifest.source,
            chartSHA256: Dictionary(uniqueKeysWithValues: paper.charts.map { ($0.kind.rawValue, $0.sha256) }),
            standards: statusA.provenance + negative.report.standards, notes: notes, refractiveIndex: reflection.refractiveIndex,
            surfaceReflectance: reflection.surfaceReflectance, dyeCurves: reading,
            dyeCurvesChosenBy: dyeCurves == nil ? checked.choice : .commandLine, neutralChecks: checks,
            chartMinimumDensity: lowest, modelMinimumDensity: densitometer.minimumDensities, baseWavelengths: base.x,
            baseReflectance: base.y, curves: curves, curveResiduals: residuals(scale.map(\.statusA), fitted),
            engineForm: try engineForm(paper.id, scale: scale, densitometer: densitometer),
            negative: try printing(negative, on: paper, statusM: statusM),
            internalReflectanceTable: reflection.internalReflectanceTable(), neutralScale: scale)
    }

    static func choice(from checks: [NeutralCheck]) -> (reading: PaperDyeCurves, choice: Choice) {
        let ranked = checks.sorted { $0.rms < $1.rms }
        guard let best = ranked.first else { return (.fallback, .assumption) }
        let isClear = ranked.dropFirst().allSatisfy { $0.rms - best.rms > decisiveRMSGap }
        return (best.dyeCurves, isClear && best.maxAbsResidual <= DyeSumCheck.targetMaxResidual ? .neutralCheck : .inconclusiveNeutralCheck)
    }

    /// Each channel's base reflectance at its responsivity's centroid, linear between and held outside.
    private static func baseCurve(minimumDensities: [Double], statusA: SpectralResponsivities, reflection: PaperReflection)
        throws(PaperPrintError) -> DigitizedCurve
    {
        var points: [(nanometers: Double, reflectance: Double)] = []
        for (weights, density) in zip(statusA.channels, minimumDensities) {
            let reflectance = try reflection.baseReflectance(forMinimumDensity: density)
            points.append((weights.dot(statusA.wavelengths) / weights.reduce(0, +), reflectance))
        }
        points.sort { $0.nanometers < $1.nanometers }
        return DigitizedCurve(name: "base", x: points.map(\.nanometers), y: points.map(\.reflectance))
    }

    private static func neutralChecks(_ chart: DigitizedChart, base: DigitizedCurve, reflection: PaperReflection)
        -> [NeutralCheck]
    {
        let dyes = NegativeDyeSet.Dye.allCases.map(\.rawValue)
        guard let neutral = DyeSumCheck.neutrals.first(where: { chart.curve(named: $0) != nil }),
            let aligned = chart.aligned(dyes + [neutral])
        else { return [] }
        let kept = aligned.x.indices.filter { DyeSumCheck.imageDyeWavelengths.contains(aligned.x[$0]) }
        guard !kept.isEmpty else { return [] }
        let bases = kept.map { base.value(at: aligned.x[$0], edge: .hold) }

        var checks: [NeutralCheck] = []
        for reading in PaperDyeCurves.allCases {
            // A reading whose densities the paper couldn't show is ruled out, not an error.
            let columns = aligned.columns.compactMap { column in
                try? zip(kept, bases).map { i, base in
                    try reading.singlePassDensity(drawn: column[i], baseReflectance: base, reflection: reflection)
                }
            }
            guard columns.count == aligned.columns.count else { continue }
            let amounts = NormalEquations.solveNonNegativeLeastSquares(
                columns: Array(columns.prefix(dyes.count)), rhs: columns[dyes.count])
            let residuals = kept.indices.map { row in
                let sum = zip(amounts, columns).reduce(0) { $0 + $1.0 * $1.1[row] }
                return aligned.columns[dyes.count][kept[row]]
                    - reading.drawn(singlePassDensity: sum, baseReflectance: bases[row], reflection: reflection)
            }
            let worst = residuals.indices.max { abs(residuals[$0]) < abs(residuals[$1]) } ?? 0
            checks.append(
                NeutralCheck(
                    dyeCurves: reading, amounts: amounts, rms: residuals.rms, maxAbsResidual: residuals.maxAbs,
                    wavelengthOfMax: aligned.x[kept[worst]]))
        }
        return checks
    }

    private static func makeDyeSet(
        _ paper: DigitizedStock, reading: PaperDyeCurves, base: DigitizedCurve, reflection: PaperReflection, grid: [Double]
    ) throws(PaperPrintError) -> PaperDyeSet {
        let bases = base.resampled(onto: grid, edge: .hold)
        var dyes: [[Double]] = []
        for dye in NegativeDyeSet.Dye.allCases {
            guard let curve = paper.spectralDyeDensity.curve(named: dye.rawValue) else {
                throw .missingCurve(stock: paper.id, curve: dye.rawValue)
            }
            var singlePass: [Double] = []
            for (drawn, base) in zip(curve.resampled(onto: grid, edge: .hold), bases) {
                singlePass.append(try reading.singlePassDensity(drawn: drawn, baseReflectance: base, reflection: reflection))
            }
            guard let peak = singlePass.max(), peak > 0 else { throw .missingCurve(stock: paper.id, curve: dye.rawValue) }
            dyes.append(singlePass.map { $0 / peak })
        }
        return PaperDyeSet(reflection: reflection, baseReflectance: bases, dyes: dyes)
    }

    private static func neutralScale(
        _ characteristic: (x: [Double], columns: [[Double]]), lowest: [Double], densitometer: PaperDyeSet.Densitometer
    ) throws -> [Sample] {
        // A density the surface glare alone rules out would otherwise surface as a failed solve.
        let surface = densitometer.dyeSet.reflection.surfaceReflectance
        let highest = zip(zip(characteristic.columns, lowest), densitometer.minimumDensities).map { channel, minimum in
            (channel.0.max() ?? 0) - channel.1 + minimum
        }
        if let density = highest.max(), pow(10, -density) <= surface {
            throw PaperPrintError.densityOutOfReach(density, surfaceReflectance: surface)
        }
        var amounts = [0.0, 0.0, 0.0]
        return try characteristic.x.enumerated().map { i, logExposure in
            let target = zip(characteristic.columns, lowest).map { $0[i] - $1 }
            amounts = try densitometer.amounts(forDensityAboveMinimum: target, from: amounts)
            return Sample(logExposure: logExposure, statusA: target, dyeAmounts: amounts)
        }
    }

    private static func engineForm(_ paper: String, scale: [Sample], densitometer: PaperDyeSet.Densitometer) throws(PaperPrintError)
        -> EngineForm
    {
        let reflection = densitometer.dyeSet.reflection
        var bases: [Double] = []
        for density in densitometer.minimumDensities { bases.append(try reflection.baseReflectance(forMinimumDensity: density)) }

        let highest = NegativeDyeSet.Dye.allCases.indices.map { k in scale.map { $0.dyeAmounts[k] }.max() ?? 0 }
        let neutral = scale.map(\.dyeAmounts)
        let amounts = neutral + PrintingDensityConversion.lattice(maxAmounts: highest)
        let densities = amounts.map(densitometer.densities)
        let weight = PrintingDensityConversion.engineNeutralScaleWeight
        let weights = amounts.indices.map { $0 < neutral.count ? weight * weight : 1 }
        let columns = highest.indices.map { k in amounts.map { $0[k] } }
        var matrix: [[Double]] = []
        for (channel, base) in bases.enumerated() {
            var singlePass: [Double] = []
            for density in densities {
                singlePass.append(try reflection.singlePassDensity(forDensity: density[channel], baseReflectance: base))
            }
            guard let row = NormalEquations.solveLeastSquares(columns: columns, rhs: singlePass, weights: weights) else {
                throw .singularConversion(paper)
            }
            matrix.append(row)
        }
        let modeled = amounts.map { amounts in
            zip(matrix, bases).map { reflection.density(singlePassDensity: $0.dot(amounts), baseReflectance: $1) }
        }
        return EngineForm(
            matrix: matrix, baseReflectance: bases,
            neutralScale: residuals(Array(densities.prefix(neutral.count)), Array(modeled.prefix(neutral.count))),
            lattice: residuals(Array(densities.dropFirst(neutral.count)), Array(modeled.dropFirst(neutral.count))))
    }

    private static func printing(_ negative: Negative, on paper: DigitizedStock, statusM: SpectralResponsivities) throws
        -> NegativePrinting
    {
        let sensitivity = try PaperSensitivity.responsivities(
            chart: paper.spectralSensitivity, stock: paper.id, grid: statusM.wavelengths)
        let dyeSet = negative.reconstruction.dyeSet
        let (statusM, printing) = (dyeSet.densitometer(statusM), dyeSet.densitometer(sensitivity))
        func points(_ amounts: [[Double]]) -> [PrintingDensityConversion.Point] {
            amounts.map { PrintingDensityConversion.Point(dyeAmounts: $0, statusM: statusM, printingDensity: printing) }
        }
        let conversions = try NegativeDyeSetReport.ConversionSet.fitting(
            printingDensity: sensitivity.name, neutralScale: points(negative.reconstruction.neutralScale.samples.map(\.dyeAmounts)),
            lattice: points(PrintingDensityConversion.lattice(maxAmounts: negative.report.latticeMaxAmounts)))
        guard let engine = conversions.engine else {
            throw DyeSetError.singularFit(PrintingDensityConversion.Model.dyeAmountsWithOffset.formula)
        }
        let academy = negative.reconstruction.engineConversion.matrix
        return NegativePrinting(
            stock: negative.report.stock, conversions: conversions,
            matrixChangeFromAcademy: zip(engine.matrix, academy).flatMap { row, academyRow in zip(row, academyRow).map { $0 - $1 } }.maxAbs)
    }

    /// Per channel over rows of (red, green, blue).
    private static func residuals(_ measured: [[Double]], _ modeled: [[Double]]) -> PrintingDensityConversion.Residuals {
        let perChannel = SpectralResponsivities.Channel.allCases.indices.map { channel in
            zip(measured, modeled).map { $0[channel] - $1[channel] }
        }
        return PrintingDensityConversion.Residuals(
            sampleCount: measured.count, rms: perChannel.map(\.rms), maxAbs: perChannel.map(\.maxAbs))
    }
}

extension SlideFilmReport {
    /// - Parameter midGrayLogExposure: defaults to the chart's camera stop 0.
    static func making(
        _ film: DigitizedStock, statusA: StandardsTables.StatusA, midGrayLogExposure: Double? = nil, tool: String
    ) throws -> SlideFilmReport {
        guard film.manifest.filmType == .slideFilm else { throw SlideFilmError.notASlideFilm(film.id) }
        guard let midGray = midGrayLogExposure ?? film.characteristic.entry.cameraStops?.stopZeroLogExposure else {
            throw SlideFilmError.missingMidGray(film.id)
        }
        let responsivities = statusA.responsivities
        guard let characteristic = film.characteristic.aligned(SpectralResponsivities.Channel.allCases.map(\.rawValue)),
            !characteristic.x.isEmpty
        else { throw DyeSetError.missingCurve(stock: film.id, curve: "characteristic red, green and blue") }
        let lowest = film.characteristic.lowestDensities

        let base = try baseCurve(minimumDensities: lowest, statusA: responsivities)
        let dyeSet = try makeDyeSet(film, base: base, grid: responsivities.wavelengths)
        let densitometer = dyeSet.densitometer(responsivities)
        let scale = try neutralScale(characteristic, lowest: lowest, densitometer: densitometer)
        let (curves, residuals) = try dyeCurves(scale, midGray: midGray, densitometer: densitometer, film: film.id)
        let highest = NegativeDyeSet.Dye.allCases.indices.map { k in scale.map { $0.dyeAmounts[k] }.max() ?? 0 }
        let (trials, failed) = try bandTrials(
            film, characteristic, lowest: lowest, dyeSet: dyeSet, scale: scale, midGray: midGray, responsivities: responsivities)
        let chosen = choosing(trials)
        let source = film.manifest.source
        let hashes = Dictionary(uniqueKeysWithValues: film.charts.map { ($0.kind.rawValue, $0.sha256) })

        return SlideFilmReport(
            tool: tool, film: film.id, source: source, chartSHA256: hashes,
            standards: statusA.provenance, notes: notes, midGrayLogExposure: midGray,
            neutralCheck: DyeSumCheck.acceptance(film.spectralDyeDensity, filmType: .slideFilm).map(NeutralCheck.init),
            chartMinimumDensity: lowest, modelMinimumDensity: densitometer.minimumDensities, baseWavelengths: base.x, baseDensity: base.y,
            curves: curves, curveResiduals: residuals,
            bins: Bins(dyeSet),
            viewing: SlideViewing.comparing(dyeSet, over: PrintingDensityConversion.lattice(maxAmounts: highest)), neutralScale: scale,
            parameters: SlideFilmParameters(
                tool: tool, film: film.id, source: source, chartSHA256: hashes, standards: statusA.provenance,
                notes: notes + SlideFilmParameters.notes, midGrayLogExposure: midGray, baseWavelengths: base.x, baseDensity: base.y,
                dyes: chosen.dyes, curves: chosen.curves, curveResiduals: chosen.curveResiduals, bins: Bins(chosen.dyeSet),
                colorShift: chosen.colorShift),
            bandTrials: trials.map(\.colorShift), failedBandCounts: failed)
    }

    private struct BandTrial {
        let dyes: [SlideDyeFit]
        let dyeSet: NegativeDyeSet
        let curves: [SlideCurveFit]
        let curveResiduals: PrintingDensityConversion.Residuals
        let colorShift: SlideColorShift
    }

    /// The film rebuilt with one band per dye, two, and so on.
    private static func bandTrials(
        _ film: DigitizedStock, _ characteristic: (x: [Double], columns: [[Double]]), lowest: [Double], dyeSet: NegativeDyeSet,
        scale: [Sample], midGray: Double, responsivities: SpectralResponsivities
    ) throws -> (trials: [BandTrial], failed: [Int]) {
        let fits = try NegativeDyeSet.Dye.allCases.enumerated().map { k, dye in
            guard let traced = film.spectralDyeDensity.curve(named: dye.rawValue), let first = traced.x.first, let last = traced.x.last
            else { throw DyeSetError.missingCurve(stock: film.id, curve: dye.rawValue) }
            let inside = dyeSet.wavelengths.indices.filter { (first...last).contains(dyeSet.wavelengths[$0]) }
            return SlideDyeFit.fittings(
                dye, DigitizedCurve(name: dye.rawValue, x: inside.map { dyeSet.wavelengths[$0] }, y: inside.map { dyeSet.dyes[k][$0] }))
        }
        return try succeeding(1...(fits.map(\.count).max() ?? 1)) { bandCount in
            let dyes = fits.compactMap { $0.prefix(bandCount).last }
            let fitted = NegativeDyeSet(
                wavelengths: dyeSet.wavelengths, minimumDensity: dyeSet.minimumDensity,
                dyes: dyes.map { dyeSet.wavelengths.map($0.density) })
            let densitometer = fitted.densitometer(responsivities)
            let fittedScale = try neutralScale(characteristic, lowest: lowest, densitometer: densitometer)
            let (curves, residuals) = try dyeCurves(fittedScale, midGray: midGray, densitometer: densitometer, film: film.id)
            return BandTrial(
                dyes: dyes, dyeSet: fitted, curves: curves, curveResiduals: residuals,
                colorShift: .comparing(fitted: fitted, fittedScale, bandCount: bandCount, traced: dyeSet, scale))
        }
    }

    /// Crude dyes may not reach the sheet's densities, so one failed trial doesn't stop the rest; throws only if all fail.
    static func succeeding<Trial>(_ bandCounts: ClosedRange<Int>, _ trial: (Int) throws -> Trial) throws -> (
        trials: [Trial], failed: [Int]
    ) {
        var trials: [Trial] = []
        var failed: [Int] = []
        var lastError: (any Error)?
        for bandCount in bandCounts {
            do { trials.append(try trial(bandCount)) } catch {
                failed.append(bandCount)
                lastError = error
            }
        }
        if trials.isEmpty, let lastError { throw lastError }
        return (trials, failed)
    }

    /// The fewest bands that meet the target, else the closest.
    private static func choosing(_ trials: [BandTrial]) -> BandTrial {
        trials.first { $0.colorShift.maxDeltaE76 <= SlideFilmParameters.targetMaxDeltaE76 }
            ?? trials.dropFirst().reduce(trials[0]) { $1.colorShift.maxDeltaE76 < $0.colorShift.maxDeltaE76 ? $1 : $0 }
    }

    private static func dyeCurves(
        _ scale: [Sample], midGray: Double, densitometer: NegativeDyeSet.Densitometer, film: String
    ) throws(SlideFilmError) -> (curves: [SlideCurveFit], residuals: PrintingDensityConversion.Residuals) {
        let x = scale.map { $0.logExposure - midGray }
        var curves: [SlideCurveFit] = []
        for (k, dye) in NegativeDyeSet.Dye.allCases.enumerated() {
            guard let fit = SlideCurveFit.fitting(dye, DigitizedCurve(name: dye.rawValue, x: x, y: scale.map { $0.dyeAmounts[k] }))
            else { throw .noStraightLine(stock: film, dye: dye.rawValue) }
            curves.append(fit)
        }
        let fitted = x.map { x in densitometer.densityAboveMinimum(curves.map { $0.amount(at: x) }) }
        return (curves, .init(measured: scale.map(\.statusA), modeled: fitted))
    }

    /// Density at each channel's centroid, linear between and held outside, that reads as the three minimum densities.
    private static func baseCurve(minimumDensities: [Double], statusA: SpectralResponsivities) throws(DyeSetError) -> DigitizedCurve {
        let centroids = statusA.centroids.sorted()
        // Three unit shares, one per centroid, solved for like dyes on a clear base.
        let shares = centroids.indices.map { k in
            DigitizedCurve(name: "base", x: centroids, y: centroids.indices.map { $0 == k ? 1 : 0 })
                .resampled(onto: statusA.wavelengths, edge: .hold)
        }
        let clear = NegativeDyeSet(
            wavelengths: statusA.wavelengths, minimumDensity: statusA.wavelengths.map { _ in 0 }, dyes: shares)
        let densities = try clear.densitometer(statusA).amounts(forDensityAboveMinimum: minimumDensities, from: [0, 0, 0])
        return DigitizedCurve(name: "base", x: centroids, y: densities)
    }

    private static func makeDyeSet(_ film: DigitizedStock, base: DigitizedCurve, grid: [Double]) throws(DyeSetError) -> NegativeDyeSet {
        var dyes: [[Double]] = []
        for dye in NegativeDyeSet.Dye.allCases {
            guard let drawn = film.spectralDyeDensity.curve(named: dye.rawValue)?.resampled(onto: grid, edge: .hold),
                let peak = drawn.max(), peak > 0
            else { throw .missingCurve(stock: film.id, curve: dye.rawValue) }
            dyes.append(drawn.map { $0 / peak })
        }
        return NegativeDyeSet(wavelengths: grid, minimumDensity: base.resampled(onto: grid, edge: .hold), dyes: dyes)
    }

    /// Solved from the clear end, where no dye is a close first guess.
    private static func neutralScale(
        _ characteristic: (x: [Double], columns: [[Double]]), lowest: [Double], densitometer: NegativeDyeSet.Densitometer
    ) throws(DyeSetError) -> [Sample] {
        var amounts = [0.0, 0.0, 0.0]
        var samples: [Sample] = []
        for (i, logExposure) in characteristic.x.enumerated().reversed() {
            let target = zip(characteristic.columns, lowest).map { $0[i] - $1 }
            amounts = try densitometer.amounts(forDensityAboveMinimum: target, from: amounts)
            samples.append(Sample(logExposure: logExposure, statusA: target, dyeAmounts: amounts))
        }
        return samples.reversed()
    }
}

extension SlideFilmReport.NeutralCheck {
    /// `DyeSumCheck` lists yellow, magenta, cyan.
    init(_ check: DyeSumCheck) {
        self.init(
            amounts: check.scales.reversed(), rms: check.rms, maxAbsResidual: check.maxAbsResidual,
            wavelengthOfMax: check.wavelengthOfMax, meetsTarget: check.meetsTarget)
    }
}

extension SlideFilmReport.Bins {
    init(_ dyeSet: NegativeDyeSet) {
        let binned = dyeSet.resampled(onto: SlideViewing.bins.wavelengths)
        self.init(wavelengths: binned.wavelengths, baseDensity: binned.minimumDensity, dyes: binned.dyes)
    }
}

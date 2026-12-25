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
        let curves = try NegativeDyeSet.Dye.allCases.enumerated().map { k, dye in
            let curve = DigitizedCurve(
                name: dye.rawValue, x: scale.map { $0.logExposure - midGray }, y: scale.map { $0.dyeAmounts[k] })
            guard let fit = SlideCurveFit.fitting(dye, curve) else {
                throw SlideFilmError.noStraightLine(stock: film.id, dye: dye.rawValue)
            }
            return fit
        }
        let fitted = scale.map { sample in
            densitometer.densityAboveMinimum(curves.map { $0.amount(at: sample.logExposure - midGray) })
        }
        let highest = NegativeDyeSet.Dye.allCases.indices.map { k in scale.map { $0.dyeAmounts[k] }.max() ?? 0 }
        let binned = dyeSet.resampled(onto: SlideViewing.bins.wavelengths)

        return SlideFilmReport(
            tool: tool, film: film.id, source: film.manifest.source,
            chartSHA256: Dictionary(uniqueKeysWithValues: film.charts.map { ($0.kind.rawValue, $0.sha256) }),
            standards: statusA.provenance, notes: notes, midGrayLogExposure: midGray,
            neutralCheck: DyeSumCheck.acceptance(film.spectralDyeDensity, filmType: .slideFilm).map(NeutralCheck.init),
            chartMinimumDensity: lowest, modelMinimumDensity: densitometer.minimumDensities, baseWavelengths: base.x, baseDensity: base.y,
            curves: curves, curveResiduals: .init(measured: scale.map(\.statusA), modeled: fitted),
            bins: Bins(wavelengths: binned.wavelengths, baseDensity: binned.minimumDensity, dyes: binned.dyes),
            viewing: SlideViewing.comparing(dyeSet, over: PrintingDensityConversion.lattice(maxAmounts: highest)), neutralScale: scale)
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

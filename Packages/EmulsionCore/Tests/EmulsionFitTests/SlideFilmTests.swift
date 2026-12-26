import Foundation
import Testing

@testable import EmulsionFit

/// A synthetic slide built here from known dye amounts; no datasheet or standards data.
struct SlideFilmTests {
    static let grid = SpectralResponsivities.grid
    static let statusA = PaperPrintTests.statusA
    static let midGray = -1.1
    static let neutralAmounts = [0.9, 0.8, 1.1]

    /// As a sheet draws them, not peak-normalized; cyan, magenta, yellow with unwanted absorptions.
    static let dyes = PaperPrintTests.dyes

    /// MOV-221's test curves, offset 0.
    static let trueCurves = [(1.72, 0.62, 0.24, -1.20, 0.22), (1.78, 0.60, 0.23, -1.38, 0.24), (1.82, 0.59, 0.22, -1.45, 0.25)]
        .enumerated().map { k, p in
            SlideCurveFit(
                dye: NegativeDyeSet.Dye.allCases[k], offset: 0, gamma: p.0, highlightExposure: p.1, highlightWidth: p.2,
                shadowExposure: p.3, shadowWidth: p.4, rms: 0, maxAbs: 0, anyParameterAtBound: false, termination: .exactFit)
        }

    /// Bell curves over wavenumber with Lorentzian feet and side absorptions, so our bands can't match them exactly.
    static let unlikeOurBands = [(660.0, 1500.0, 0.10, 410.0), (546, 1900, 0.16, 400), (446, 2300, 0.05, 560)].map {
        center, width, share, side in
        grid.map { nm in
            let bell = exp(-0.5 * pow((1e7 / nm - 1e7 / center) / width, 2))
            return 0.5 * (0.93 * bell + 0.07 / (1 + pow((nm - center) / 40, 2)) + share / (1 + pow((nm - side) / 35, 2)))
        }
    }

    /// Built once: fitting the bands takes seconds in a debug build.
    static let unlikeOurBandsReport = Result<SlideFilmReport, any Error> { try report(slide(dyes: unlikeOurBands)) }

    static func dyeSet(base: [Double], dyes: [[Double]] = Self.dyes) -> NegativeDyeSet {
        NegativeDyeSet(
            wavelengths: grid, minimumDensity: base,
            dyes: dyes.map { dye in
                let peak = dye.max() ?? 1
                return dye.map { $0 / peak }
            })
    }

    static let flatBase = grid.map { _ in 0.15 }

    static func dyeChart(drawsNeutral: Bool = true, dyes: [[Double]] = Self.dyes) throws -> DigitizedChart {
        let neutral = grid.indices.map { i in zip(neutralAmounts, dyes).reduce(0) { $0 + $1.0 * $1.1[i] } }
        return try PaperPrintTests.chart(
            .spectralDyeDensity, ["wavelength_nm"] + PaperPrintTests.dyeNames + (drawsNeutral ? ["visual_neutral"] : []), x: grid,
            [dyes[2], dyes[1], dyes[0]] + (drawsNeutral ? [neutral] : []))
    }

    static func slide(
        base: [Double] = flatBase, filmType: StockManifest.FilmType = .slideFilm, drawsNeutral: Bool = true,
        dyes: [[Double]] = Self.dyes
    ) throws -> DigitizedStock {
        let exposures = (0...100).map { Double($0 - 80) / 20 }
        let set = dyeSet(base: base, dyes: dyes)
        let densities = exposures.map { x in statusA.densities(of: set.spectralDensity(trueCurves.map { $0.amount(at: x - midGray) })) }
        return PaperPrintTests.stock(
            "test-slide", filmType,
            [
                try PaperPrintTests.chart(
                    .characteristic, ["log_exposure_lux_s", "red", "green", "blue"], x: exposures,
                    (0..<3).map { c in densities.map { $0[c] } }),
                try PaperPrintTests.sensitivityChart(), try dyeChart(drawsNeutral: drawsNeutral, dyes: dyes),
            ])
    }

    static func report(_ film: DigitizedStock, midGray: Double? = Self.midGray) throws -> SlideFilmReport {
        try SlideFilmReport.making(
            film, statusA: .init(responsivities: statusA, provenance: []), midGrayLogExposure: midGray, tool: "test")
    }

    /// Stops from mid-gray and dye amounts, from MOV-221; recomputed in NumPy.
    static let curveValues: [(Double, [Double])] = [
        (0, [1.0948, 1.0957, 1.0989]), (2, [0.3017, 0.2818, 0.2666]), (-4, [2.8718, 3.0439, 3.1209]),
    ]

    @Test(arguments: curveValues)
    func curveFallsWithExposure(_ stops: Double, _ expected: [Double]) {
        for (curve, amount) in zip(Self.trueCurves, expected) { #expect(abs(curve.amount(at: stops * log10(2)) - amount) < 5e-5) }
    }

    @Test func knownSlideIsRecovered() throws {
        let report = try Self.report(Self.slide())
        for sample in report.neutralScale {
            let expected = Self.trueCurves.map { $0.amount(at: sample.logExposure - Self.midGray) }
            #expect(zip(sample.dyeAmounts, expected).allSatisfy { abs($0 - $1) < 2e-3 })
        }
        #expect(report.neutralScale.map(\.logExposure) == report.neutralScale.map(\.logExposure).sorted())
        for (curve, expected) in zip(report.curves, Self.trueCurves) {
            #expect(curve.dye == expected.dye && curve.termination.converged && !curve.anyParameterAtBound)
            #expect(curve.maxAbs < 1e-4)
            #expect(abs(curve.gamma - expected.gamma) < 0.005)
            #expect(abs(curve.highlightExposure - expected.highlightExposure) < 0.002)
            #expect(abs(curve.highlightWidth - expected.highlightWidth) < 0.002)
            #expect(abs(curve.shadowExposure - expected.shadowExposure) < 0.002)
            #expect(abs(curve.shadowWidth - expected.shadowWidth) < 0.002)
        }
        #expect(report.curveResiduals.maxAbs.allSatisfy { $0 < 1e-3 })
        let check = try #require(report.neutralCheck)
        #expect(check.meetsTarget && check.maxAbsResidual < 1e-9)
        #expect(zip(check.amounts, Self.neutralAmounts).allSatisfy { abs($0 - $1) < 1e-9 })
    }

    /// The real base's spectrum is unknown; its three measured densities still have to come back exactly.
    @Test func modeledBaseReadsAsTheChartsMinimumDensities() throws {
        let yellowish = Self.grid.map { 0.12 + 0.1 * exp(-($0 - 360) / 60) }
        let report = try Self.report(Self.slide(base: yellowish))
        #expect(report.chartMinimumDensity[2] > report.chartMinimumDensity[0] + 0.01)
        #expect(zip(report.modelMinimumDensity, report.chartMinimumDensity).allSatisfy { abs($0 - $1) < 1e-9 })
        #expect(report.baseWavelengths == report.baseWavelengths.sorted())
    }

    /// NumPy gives 0.355, 0.268 and 0.392 at most for these three lights on similar dyes.
    @Test func sixteenWavelengthsSeeTheSlideLikeFiveNanometers() throws {
        let report = try Self.report(Self.slide())
        #expect(report.bins.wavelengths == Array(stride(from: 400.0, through: 700, by: 20)))
        #expect(report.bins.dyes.allSatisfy { $0.count == 16 } && report.bins.baseDensity.count == 16)
        #expect(report.viewing.map(\.light) == SlideViewing.Light.allCases)
        for viewing in report.viewing {
            #expect(abs(viewing.weights.reduce(0) { $0 + $1[1] } - 1) < 1e-12)
            #expect(viewing.maxDeltaE76 > 0 && viewing.maxDeltaE76 < 0.5, "\(viewing.light): \(viewing.maxDeltaE76)")
        }
    }

    @Test func bandsRecoverADyeMadeOfBands() throws {
        let fits = SlideDyeFit.fittings(.magenta, DigitizedCurve(name: "m", x: Self.grid, y: Self.dyes[1].map { $0 / 0.5 }))
        let fit = try #require(fits.last)
        #expect(fits.count == 2 && fit.maxAbs < 1e-3)
        #expect(zip(fit.bands.map(\.center), [440, 549]).allSatisfy { abs($0 - $1) < 1 })
        #expect(zip(fit.bands.map(\.height), [0.14, 1]).allSatisfy { abs($0 - $1) < 0.01 })
    }

    /// A sheet may stop where a dye is still high, or still rising toward a peak it doesn't show.
    @Test(arguments: [405.0, 390.0, 440.0])
    func bandsFitADyeCutOffByTheTrace(_ peak: Double) throws {
        let x = Array(stride(from: 405.0, through: 680, by: 5))
        let y = x.map { exp(-0.5 * pow(($0 - peak) / 40, 2)) + 0.3 * exp(-0.5 * pow(($0 - 690) / 30, 2)) }
        let fits = SlideDyeFit.fittings(.yellow, DigitizedCurve(name: "y", x: x, y: y))
        #expect(fits.allSatisfy { $0.termination.converged }, "\(fits.map(\.termination))")
        #expect(try #require(fits.last).maxAbs < 2e-3, "\(fits)")
    }

    /// Four bands are more than this dye needs; the spare one drifts off the trace, where no sample fixes its shape.
    @Test func aSpareBandStillConverges() {
        let x = Array(stride(from: 405.0, through: 680, by: 5))
        let drawn = x.map { nm in
            let bell = exp(-0.5 * pow((1e7 / nm - 1e7 / 435) / 1400, 2))
            return ((bell + 0.04 + 0.01 * exp((nm - 680) / 30)) * 500).rounded() / 500
        }
        let peak = drawn.max() ?? 1
        let fits = SlideDyeFit.fittings(.yellow, DigitizedCurve(name: "y", x: x, y: drawn.map { $0 / peak }))
        #expect(fits.count == SlideDyeFit.bandLimit && fits.allSatisfy { $0.termination.converged }, "\(fits)")
    }

    @Test func aFailedBandCountLeavesTheOthers() throws {
        let error = DyeSetError.missingCurve(stock: "s", curve: "c")
        let result = try SlideFilmReport.succeeding(1...3) { if $0 == 1 { throw error } else { $0 } }
        #expect(result.trials == [2, 3] && result.failed == [1])
        #expect(throws: error) { try SlideFilmReport.succeeding(1...2) { _ -> Int in throw error } }
    }

    @Test func ourDyesKeepTheSlidesColors() throws {
        let report = try Self.unlikeOurBandsReport.get()
        let trials = report.bandTrials
        #expect(trials.map(\.bandCount) == Array(1...trials.count))
        #expect(try #require(trials.first).maxDeltaE76 > 2 * SlideFilmParameters.targetMaxDeltaE76)
        let parameters = report.parameters
        #expect(parameters.colorShift.maxDeltaE76 <= SlideFilmParameters.targetMaxDeltaE76, "\(trials)")
        #expect(parameters.colorShift == trials.first { $0.maxDeltaE76 <= SlideFilmParameters.targetMaxDeltaE76 })
        #expect(parameters.curveResiduals.maxAbs.allSatisfy { $0 < 5e-3 }, "\(parameters.curveResiduals)")
        for (k, dye) in parameters.dyes.enumerated() {
            #expect(zip(parameters.bins.wavelengths, parameters.bins.dyes[k]).allSatisfy { abs(dye.density(at: $0) - $1) < 1e-12 })
        }
    }

    /// The parameters may be published, so nothing in them may be a traced sample.
    @Test func parametersHoldNoTracedSamples() throws {
        let report = try Self.unlikeOurBandsReport.get()
        #expect(zip(report.parameters.bins.dyes, report.bins.dyes).allSatisfy { ours, traced in zip(ours, traced).allSatisfy { $0 != $1 } })
        let json = try #require(try JSONSerialization.jsonObject(with: report.parameters.reportJSON()) as? [String: Any])
        #expect(json["neutralScale"] == nil && json["chartMinimumDensity"] == nil)
    }

    @Test func withoutANeutralTheDyesAreUnchecked() throws {
        let report = try Self.report(Self.slide(drawsNeutral: false))
        #expect(report.neutralCheck == nil)
        #expect(SlideFilmSummary.text(report).contains("unchecked"))
    }

    @Test func midGrayMustBeGivenWithoutCameraStops() throws {
        let film = try Self.slide()
        #expect(throws: SlideFilmError.missingMidGray("test-slide")) { try Self.report(film, midGray: nil) }
    }

    @Test func onlySlideFilmsAreAccepted() throws {
        let film = try Self.slide(filmType: .printFilm)
        #expect(throws: SlideFilmError.notASlideFilm("test-slide")) { try Self.report(film) }
    }

    @Test func risingCurveIsRefused() {
        let x = (0...20).map { Double($0) / 10 }
        #expect(SlideCurveFit.fitting(.cyan, DigitizedCurve(name: "c", x: x, y: x)) == nil)
    }

    @Test func auditExpectsSlidesToFall() throws {
        let chart = try Self.slide().characteristic
        #expect(StockDataAudit.reversals(chart, filmType: .slideFilm).isEmpty)
        let steep = try PaperPrintTests.chart(
            .characteristic, ["log_exposure_lux_s", "red", "green", "blue"], x: [0, 1, 2], [[5, 2, 4], [3, 2, 1], [3, 2, 1]])
        #expect(StockDataAudit.reversals(steep, filmType: .slideFilm).count == 1)
        #expect(StockDataAudit.reversals(steep, filmType: .cameraNegative).count == 3)
    }

    @Test func slideParsesItsOptions() throws {
        let shared = FitCommand.StockOptions(stock: "s", out: URL(filePath: "/tmp/o", directoryHint: .isDirectory))
        let arguments = ["slide", "--stock", "s", "--out", "/tmp/o"]
        #expect(try FitCommand(arguments: arguments) == .slide(.init(shared: shared)))
        #expect(
            try FitCommand(arguments: arguments + ["--mid-gray-log-exposure", "-1.1"])
                == .slide(.init(shared: shared, midGrayLogExposure: -1.1)))
        #expect(throws: CommandLineError.invalidNumber(option: "--mid-gray-log-exposure", text: "inf")) {
            try FitCommand(arguments: arguments + ["--mid-gray-log-exposure", "inf"])
        }
    }
}

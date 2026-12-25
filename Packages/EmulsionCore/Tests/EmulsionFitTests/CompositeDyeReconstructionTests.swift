import Foundation
import Testing

@testable import EmulsionFit

@Suite("Still C-41 composite dye reconstruction (MOV-220)")
struct CompositeDyeReconstructionTests {
    static let wavelengths = Array(stride(from: 380.0, through: 740.0, by: 5.0))

    private static func gaussian(peak: Double, width: Double, on grid: [Double] = wavelengths) -> [Double] {
        grid.map { exp(-0.5 * pow(($0 - peak) / width, 2)) }
    }

    private static func dummyChartEntry(curves: [String]) -> StockManifest.Chart {
        let axis = StockManifest.Axis(pixelsPerUnit: 2)
        let spans = Dictionary(
            uniqueKeysWithValues: curves.map {
                ($0, StockManifest.CurveExtent(xRange: [380, 740], interpolatedSpans: [], sharedSpans: nil))
            })
        return StockManifest.Chart(
            file: "spectral-dye-density.csv",
            sha256: String(repeating: "0", count: 64),
            gridStep: 5,
            conditions: "synthetic test",
            xAxis: axis,
            yAxis: axis,
            uncertainty: StockManifest.Uncertainty(x: 0.5, y: 0.01, note: "synthetic"),
            curves: spans,
            cameraStops: nil)
    }

    private static func syntheticPrior() throws -> CompositeDyeReconstruction.DyePrior {
        let cyan = DigitizedCurve(
            name: "cyan", x: wavelengths,
            y: zip(gaussian(peak: 660, width: 42), gaussian(peak: 520, width: 55)).map { $0 + 0.08 * $1 })
        let magenta = DigitizedCurve(
            name: "magenta", x: wavelengths,
            y: zip(gaussian(peak: 545, width: 34), gaussian(peak: 435, width: 25)).map { $0 + 0.14 * $1 })
        let yellow = DigitizedCurve(name: "yellow", x: wavelengths, y: gaussian(peak: 448, width: 28))
        return try CompositeDyeReconstruction.DyePrior(stock: "synthetic-ecn2-prior", dyes: [cyan, magenta, yellow])
    }

    private static func syntheticCompositeChart(
        prior: CompositeDyeReconstruction.DyePrior,
        trueShifts: [Double],
        trueAmounts: [Double]
    ) throws -> DigitizedChart {
        let minDensity = wavelengths.map { 0.18 + 0.52 * max(0, (680 - $0) / 300) }
        var lines = ["wavelength_nm,midscale_neutral,minimum_density"]
        for (i, lambda) in wavelengths.enumerated() {
            let net = zip(trueAmounts, zip(prior.dyes, trueShifts)).reduce(0.0) { acc, item in
                acc + item.0 * item.1.0.value(at: lambda - item.1.1, edge: .hold)
            }
            let mid = minDensity[i] + net
            lines.append(String(format: "%.1f,%.6f,%.6f", lambda, mid, minDensity[i]))
        }
        let csv = lines.joined(separator: "\n") + "\n"
        return try DigitizedChart(
            kind: .spectralDyeDensity,
            entry: dummyChartEntry(curves: ["midscale_neutral", "minimum_density"]),
            file: "spectral-dye-density.csv",
            text: csv,
            sha256: DigitizedChart.sha256(of: Data(csv.utf8))
        )
    }

    private static func syntheticSeparatedChart(
        prior: CompositeDyeReconstruction.DyePrior,
        trueAmounts: [Double]
    ) throws -> DigitizedChart {
        let minDensity = wavelengths.map { 0.18 + 0.52 * max(0, (680 - $0) / 300) }
        var lines = ["wavelength_nm,yellow,magenta,cyan,midscale_neutral,minimum_density"]
        for (i, lambda) in wavelengths.enumerated() {
            let c = prior.dyes[0].value(at: lambda, edge: .hold)
            let m = prior.dyes[1].value(at: lambda, edge: .hold)
            let y = prior.dyes[2].value(at: lambda, edge: .hold)
            let mid = minDensity[i] + trueAmounts[0] * c + trueAmounts[1] * m + trueAmounts[2] * y
            lines.append(String(format: "%.1f,%.6f,%.6f,%.6f,%.6f,%.6f", lambda, y, m, c, mid, minDensity[i]))
        }
        let csv = lines.joined(separator: "\n") + "\n"
        return try DigitizedChart(
            kind: .spectralDyeDensity,
            entry: dummyChartEntry(curves: ["yellow", "magenta", "cyan", "midscale_neutral", "minimum_density"]),
            file: "spectral-dye-density.csv",
            text: csv,
            sha256: DigitizedChart.sha256(of: Data(csv.utf8))
        )
    }

    private static func syntheticStandards() -> StandardsTables {
        let grid = SpectralResponsivities.grid
        func gaussResp(_ name: String, peaks: [Double], width: Double) -> SpectralResponsivities {
            SpectralResponsivities(
                name: name, wavelengths: grid,
                channels: peaks.map { peak in grid.map { exp(-0.5 * pow(($0 - peak) / width, 2)) } })
        }
        return StandardsTables(
            statusM: gaussResp("Status M", peaks: [640, 540, 450], width: 22),
            academyPrintingDensity: gaussResp("APD", peaks: [670, 535, 435], width: 16),
            rp180: gaussResp("RP 180", peaks: [665, 530, 430], width: 18),
            provenance: []
        )
    }

    private static func syntheticStock(
        id: String,
        filmType: StockManifest.FilmType = .cameraNegative,
        dyeChart: DigitizedChart,
        trueDyeSet: NegativeDyeSet,
        standards: StandardsTables
    ) throws -> DigitizedStock {
        let statusM = trueDyeSet.densitometer(standards.statusM)
        var charLines = ["log_exposure_lux_s,red,green,blue"]
        for step in 0...10 {
            let logE = -2.0 + Double(step) * 0.3
            let scale = Double(step) / 6.0
            let d = statusM.densityAboveMinimum([scale * 0.9, scale * 1.0, scale * 0.95])
            let total = zip(d, statusM.minimumDensities).map { $0 + $1 }
            charLines.append(String(format: "%.2f,%.5f,%.5f,%.5f", logE, total[0], total[1], total[2]))
        }
        let charCSV = charLines.joined(separator: "\n") + "\n"
        let charChart = try DigitizedChart(
            kind: .characteristic,
            entry: dummyChartEntry(curves: ["red", "green", "blue"]),
            file: "characteristic.csv",
            text: charCSV,
            sha256: DigitizedChart.sha256(of: Data(charCSV.utf8))
        )
        let sensCSV =
            "wavelength_nm,yellow_forming_layer,magenta_forming_layer,cyan_forming_layer\n"
            + "450,1,0.1,0.1\n550,0.1,1,0.1\n650,0.1,0.1,1\n"
        let sensChart = try DigitizedChart(
            kind: .spectralSensitivity,
            entry: dummyChartEntry(curves: ["yellow_forming_layer", "magenta_forming_layer", "cyan_forming_layer"]),
            file: "spectral-sensitivity.csv",
            text: sensCSV,
            sha256: DigitizedChart.sha256(of: Data(sensCSV.utf8))
        )
        let manifest = StockManifest(
            formatVersion: StockManifest.supportedFormatVersion,
            stock: id,
            filmType: filmType,
            source: StockManifest.Source(
                publisher: "Synthetic",
                document: "TEST-C41",
                title: "Synthetic Stock",
                revision: "2026",
                url: "https://example.invalid",
                pdfSHA256: String(repeating: "0", count: 64)),
            charts: [:]
        )
        return DigitizedStock(
            id: id, manifest: manifest, characteristic: charChart, spectralSensitivity: sensChart,
            spectralDyeDensity: dyeChart)
    }

    @Test("Composite-only C-41 CSV parses and recovers shifted prior dyes including near and beyond ±15 nm bounds")
    func compositeReconstructionRecoversShiftedDyes() throws {
        let prior = try Self.syntheticPrior()
        let cases: [([Double], Double)] = [
            ([6.0, -4.0, 5.0], 15.0),
            ([14.0, -14.0, 12.0], 15.0),
            ([20.0, 0.0, -18.0], 25.0),
        ]
        let trueAmounts = [0.85, 0.92, 0.78]
        for (trueShifts, limit) in cases {
            let chart = try Self.syntheticCompositeChart(prior: prior, trueShifts: trueShifts, trueAmounts: trueAmounts)
            #expect(!CompositeDyeReconstruction.hasSeparatedDyes(chart))

            let unshifted = try CompositeDyeReconstruction.reconstruct(
                chart: chart, stock: "synthetic-c41", prior: prior, maxWavelengthShiftNm: 0)
            let shifted = try CompositeDyeReconstruction.reconstruct(
                chart: chart, stock: "synthetic-c41", prior: prior, maxWavelengthShiftNm: limit)

            #expect(shifted.midscale.rms < unshifted.midscale.rms)
            #expect(shifted.midscale.maxAbsResidual < 0.01, "max |r| = \(shifted.midscale.maxAbsResidual)")
            #expect(shifted.midscale.meetsTarget)
            #expect(shifted.summary.priorStock == "synthetic-ecn2-prior")
            #expect(shifted.summary.provenanceNote.contains("CD-4"))
            for (got, expected) in zip(shifted.summary.wavelengthShiftsNm, trueShifts) {
                #expect(abs(got - expected) < 0.5, "limit \(limit): shift \(got) vs \(expected)")
            }
            for (got, expected) in zip(shifted.midscale.amounts, trueAmounts) {
                #expect(abs(got - expected) < 0.02, "limit \(limit): amount \(got) vs \(expected)")
            }
            #expect(shifted.summary.dyesAtShiftLimit.isEmpty)
        }

        // Tiny shift limit exercises the fallback sub-schedule cleanly.
        let tinyChart = try Self.syntheticCompositeChart(prior: prior, trueShifts: [0.01, 0, 0], trueAmounts: trueAmounts)
        let tinyResult = try CompositeDyeReconstruction.reconstruct(
            chart: tinyChart, stock: "tiny", prior: prior, maxWavelengthShiftNm: 0.02)
        #expect(tinyResult.midscale.maxAbsResidual < 0.005)
    }

    @Test("Wavelengths where a shifted prior dye would be untraced are left out of the fit")
    func fitUsesOnlyTracedPriorWavelengths() throws {
        let full = try Self.syntheticPrior()
        let chart = try Self.syntheticCompositeChart(prior: full, trueShifts: [8, 10, 12], trueAmounts: [0.85, 0.92, 0.78])
        let traced = try CompositeDyeReconstruction.DyePrior(
            stock: "traced-from-410",
            dyes: full.dyes.map { curve in
                let kept = curve.x.indices.filter { curve.x[$0] >= 410 }
                return DigitizedCurve(name: curve.name, x: kept.map { curve.x[$0] }, y: kept.map { curve.y[$0] })
            })
        let result = try CompositeDyeReconstruction.reconstruct(chart: chart, stock: "s", prior: traced)
        #expect(result.midscale.wavelengths.first == 430)
        for (got, expected) in zip(result.summary.wavelengthShiftsNm, [8.0, 10, 12]) {
            #expect(abs(got - expected) < 0.5, "shift \(got) vs \(expected)")
        }
    }

    @Test("A shift that stops at the limit is named in the summary and the provenance note")
    func shiftAtTheLimitIsFlagged() throws {
        let prior = try Self.syntheticPrior()
        let chart = try Self.syntheticCompositeChart(prior: prior, trueShifts: [12, 0, 0], trueAmounts: [0.85, 0.92, 0.78])
        let summary = try CompositeDyeReconstruction.reconstruct(
            chart: chart, stock: "s", prior: prior, maxWavelengthShiftNm: 5
        ).summary
        #expect(summary.dyesAtShiftLimit.contains(.cyan))
        #expect(summary.provenanceNote.contains("At the shift limit"))
        let fixed = try CompositeDyeReconstruction.reconstruct(chart: chart, stock: "s", prior: prior, maxWavelengthShiftNm: 0)
        #expect(fixed.summary.dyesAtShiftLimit.isEmpty)
    }

    @Test("NegativeDyeSetReport reconstructs composite C-41 stock end-to-end and keeps separated-dye stocks untouched")
    func reportEndToEndForCompositeAndSeparatedStocks() throws {
        let prior = try Self.syntheticPrior()
        let standards = Self.syntheticStandards()
        let grid = SpectralResponsivities.grid
        let trueShifts = [4.0, -3.0, 2.0]
        let trueAmounts = [0.80, 0.88, 0.75]
        let dyeChart = try Self.syntheticCompositeChart(prior: prior, trueShifts: trueShifts, trueAmounts: trueAmounts)

        let trueDyes = zip(prior.dyes, trueShifts).map { curve, shift in
            grid.map { curve.value(at: $0 - shift, edge: .hold) }
        }
        let minOnGrid = try #require(dyeChart.curve(named: DyeSumCheck.minimumDensity)).resampled(onto: grid, edge: .hold)
        let trueDyeSet = NegativeDyeSet(wavelengths: grid, minimumDensity: minOnGrid, dyes: trueDyes)
        let compositeStock = try Self.syntheticStock(
            id: "synthetic-c41-400", dyeChart: dyeChart, trueDyeSet: trueDyeSet, standards: standards)

        // Without a dye prior, composite-only stock must throw `.missingDyePrior`.
        #expect(throws: DyeSetError.missingDyePrior(stock: "synthetic-c41-400")) {
            _ = try NegativeDyeSetReport.making(compositeStock, standards: standards, tool: "test")
        }

        // `emulsion-fit negative` has no --prior-stock, so its error must point at the command that does.
        let error = #expect(throws: NegativeFitError.self) {
            _ = try NegativeFitReport.fitting(compositeStock, standards: standards, midGrayLogExposure: -1, tool: "test")
        }
        #expect(error?.errorDescription?.contains("emulsion-fit dyes --prior-stock") == true)

        // With a dye prior, full report & printing-density conversions succeed with non-contradictory provenance.
        let report = try NegativeDyeSetReport.making(compositeStock, standards: standards, tool: "test", dyePrior: prior)
        let composite = try #require(report.compositeReconstruction)
        #expect(composite.priorStock == "synthetic-ecn2-prior")
        #expect(report.notes.contains(composite.provenanceNote))
        #expect(!report.notes.contains { $0.contains("the sheet's \"D-mins subtracted\"") })
        let engine = try #require(report.academyEngineConversion)
        #expect(engine.neutralScale.maxAbs.allSatisfy { $0 < 0.05 }, "neutralScale maxAbs = \(engine.neutralScale.maxAbs)")
        let markdown = NegativeDyeSetSummary.text(report)
        #expect(markdown.contains("Composite C-41 dye reconstruction (MOV-220)"))
        #expect(markdown.contains("synthetic-ecn2-prior"))

        // Separated-dye stock: compositeReconstruction is nil, omitted from JSON & Markdown, and rejects unexpected prior.
        let sepChart = try Self.syntheticSeparatedChart(prior: prior, trueAmounts: trueAmounts)
        let sepDyes = prior.dyes.map { $0.resampled(onto: grid, edge: .hold) }
        let sepDyeSet = NegativeDyeSet(wavelengths: grid, minimumDensity: minOnGrid, dyes: sepDyes)
        let sepStock = try Self.syntheticStock(
            id: "synthetic-ecn2-250d", dyeChart: sepChart, trueDyeSet: sepDyeSet, standards: standards)
        let sepReport = try NegativeDyeSetReport.making(sepStock, standards: standards, tool: "test")
        #expect(sepReport.compositeReconstruction == nil)
        #expect(sepReport.notes == NegativeDyeSetReport.notes)
        let sepJSON = try String(decoding: sepReport.reportJSON(), as: UTF8.self)
        #expect(!sepJSON.contains("compositeReconstruction"))
        #expect(!NegativeDyeSetSummary.text(sepReport).contains("Composite C-41"))
        #expect(throws: DyeSetError.unexpectedDyePrior(stock: "synthetic-ecn2-250d")) {
            _ = try NegativeDyeSetReport.making(sepStock, standards: standards, tool: "test", dyePrior: prior)
        }

        #expect(throws: DyeSetError.unexpectedDyePrior(stock: "synthetic-ecn2-250d")) {
            _ = try NegativeDyeSetReport.making(sepStock, standards: standards, tool: "test", maxWavelengthShiftNm: 5)
        }

        // Print film cannot be used as a camera-negative dye prior.
        let printStock = try Self.syntheticStock(
            id: "synthetic-print-2383", filmType: .printFilm, dyeChart: sepChart, trueDyeSet: sepDyeSet, standards: standards)
        #expect(throws: DyeSetError.notACameraNegative("synthetic-print-2383")) {
            _ = try CompositeDyeReconstruction.DyePrior(stock: printStock)
        }
    }

    @Test("Invalid shift limits, signed zero, and degenerate spectra are handled cleanly")
    func invalidShiftLimitsAndDegenerateSpectra() throws {
        let prior = try Self.syntheticPrior()
        let chart = try Self.syntheticCompositeChart(prior: prior, trueShifts: [0, 0, 0], trueAmounts: [0.8, 0.8, 0.8])
        for bad in [-1.0, .nan, .infinity] {
            #expect(throws: DyeSetError.self) {
                _ = try CompositeDyeReconstruction.reconstruct(chart: chart, stock: "s", prior: prior, maxWavelengthShiftNm: bad)
            }
        }
        for badText in ["-5", "nan", "inf"] {
            #expect(throws: CommandLineError.invalidNonNegativeNumber(option: "--max-shift-nm", text: badText)) {
                _ = try FitCommand(arguments: ["dyes", "--stock", "s", "--out", "/tmp/o", "--max-shift-nm", badText])
            }
        }
        // -0.0 normalizes to +0.0 so provenance does not print "±-0.0 nm".
        let negZero = try CompositeDyeReconstruction.reconstruct(chart: chart, stock: "s", prior: prior, maxWavelengthShiftNm: -0.0)
        #expect(!negZero.summary.provenanceNote.contains("±-0.0"))

        // All-negative net neutral produces zero dye amounts without error.
        let negCSV =
            (["wavelength_nm,midscale_neutral,minimum_density"]
            + stride(from: 400, through: 700, by: 10).map { "\($0),0.2,0.5" }).joined(separator: "\n") + "\n"
        let negChart = try DigitizedChart(
            kind: .spectralDyeDensity, entry: Self.dummyChartEntry(curves: ["midscale_neutral", "minimum_density"]),
            file: "neg.csv", text: negCSV, sha256: DigitizedChart.sha256(of: Data(negCSV.utf8)))
        let negResult = try CompositeDyeReconstruction.reconstruct(chart: negChart, stock: "neg", prior: prior, maxWavelengthShiftNm: 0)
        #expect(negResult.midscale.amounts == [0, 0, 0])

        // Too little of 400–700 nm to determine six parameters, or a limit wider than the prior's traced span.
        let outOfSpanCSV = "wavelength_nm,midscale_neutral,minimum_density\n360,0.5,0.2\n370,0.5,0.2\n"
        let outOfSpanChart = try DigitizedChart(
            kind: .spectralDyeDensity, entry: Self.dummyChartEntry(curves: ["midscale_neutral", "minimum_density"]),
            file: "out.csv", text: outOfSpanCSV, sha256: DigitizedChart.sha256(of: Data(outOfSpanCSV.utf8)))
        let minimum = CompositeDyeReconstruction.minimumFitWavelengths
        #expect(throws: DyeSetError.tooFewFitWavelengths(stock: "out", count: 0, minimum: minimum)) {
            _ = try CompositeDyeReconstruction.reconstruct(chart: outOfSpanChart, stock: "out", prior: prior)
        }
        #expect(throws: DyeSetError.tooFewFitWavelengths(stock: "s", count: 0, minimum: minimum)) {
            _ = try CompositeDyeReconstruction.reconstruct(chart: chart, stock: "s", prior: prior, maxWavelengthShiftNm: 1e18)
        }
    }
}

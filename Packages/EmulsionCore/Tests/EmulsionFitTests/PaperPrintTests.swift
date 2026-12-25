import EmulsionCore
import Foundation
import Testing

@testable import EmulsionFit

/// A synthetic paper and negative built here from known dye amounts; no datasheet or standards data.
struct PaperPrintTests {
    static let grid = SpectralResponsivities.grid
    static let reflection = PaperReflection()
    static let baseReflectance = 0.9
    static let dyeNames = ["yellow", "magenta", "cyan"]

    static func gaussian(_ peak: Double, _ width: Double) -> [Double] { grid.map { exp(-0.5 * pow(($0 - peak) / width, 2)) } }

    static func responsivities(_ peaks: [Double], width: Double = 15) -> SpectralResponsivities {
        SpectralResponsivities(name: "test", wavelengths: grid, channels: peaks.map { gaussian($0, width) })
    }

    static let statusA = responsivities([620, 530, 440])

    /// Single wavelengths: density there is exactly the reflection of the dyes' sum.
    static let narrow = SpectralResponsivities(
        name: "narrow", wavelengths: grid, channels: [620.0, 530, 440].map { peak in grid.map { $0 == peak ? 1 : 0 } })

    /// Cyan, magenta, yellow with unwanted absorptions.
    static let dyes = [
        zip(gaussian(650, 45), gaussian(520, 60)).map { 0.5 * $0 + 0.05 * $1 },
        zip(gaussian(549, 35), gaussian(440, 25)).map { 0.5 * $0 + 0.07 * $1 },
        gaussian(444, 30).map { 0.5 * $0 },
    ]

    static let dyeSet = PaperDyeSet(
        reflection: reflection, baseReflectance: grid.map { _ in baseReflectance }, dyes: dyes)

    static let peaks = dyes.map { $0.max() ?? 0 }

    /// In the report's unit, single-pass density at the dye's peak.
    static let trueCurves = [(1.4, 1.0, -1.3, 0.6), (1.5, 1.05, -1.35, 0.6), (1.45, 0.97, -1.2, 0.6)].enumerated().map { k, p in
        PaperCurveFit(
            dye: NegativeDyeSet.Dye.allCases[k], gamma: p.0, range: p.1, center: p.2, shape: p.3, rms: 0, maxAbs: 0,
            anyParameterAtBound: false, termination: .exactFit)
    }

    static func chart(_ kind: DigitizedChart.Kind, _ header: [String], x: [Double], _ columns: [[Double]], pixelsPerUnit: Double = 1)
        throws -> DigitizedChart
    {
        let rows = x.indices.map { i in ([x[i]] + columns.map { $0[i] }).map { "\($0)" }.joined(separator: ",") }
        let entry = StockManifest.Chart(
            file: "t.csv", sha256: String(repeating: "0", count: 64), gridStep: 5, conditions: "", xAxis: .init(pixelsPerUnit: 1),
            yAxis: .init(pixelsPerUnit: pixelsPerUnit), uncertainty: .init(x: 0, y: 0, note: ""), curves: [:], cameraStops: nil)
        let text = ([header.joined(separator: ",")] + rows).joined(separator: "\n") + "\n"
        return try DigitizedChart(kind: kind, entry: entry, file: "t.csv", data: Data(text.utf8))
    }

    static func stock(_ id: String, _ filmType: StockManifest.FilmType, _ charts: [DigitizedChart]) -> DigitizedStock {
        DigitizedStock(
            id: id,
            manifest: StockManifest(
                formatVersion: 1, stock: id, filmType: filmType,
                source: .init(publisher: "", document: "D", title: "", revision: "R", url: "", pdfSHA256: ""), charts: [:]),
            characteristic: charts[0], spectralSensitivity: charts[1], spectralDyeDensity: charts[2])
    }

    static func sensitivityChart() throws -> DigitizedChart {
        try chart(
            .spectralSensitivity, ["wavelength_nm", "yellow_forming_layer", "magenta_forming_layer", "cyan_forming_layer"], x: grid,
            [475.0, 550, 700].map { peak in gaussian(peak, 20).map { log10($0 + 1e-6) } })
    }

    /// Plots the known dyes the way `reading` says a sheet would.
    static func paper(
        _ reading: PaperDyeCurves, statusA: SpectralResponsivities = Self.statusA, drawsNeutral: Bool = true
    ) throws -> DigitizedStock {
        let exposures = (0...60).map { Double($0 - 60) / 20 }
        let densitometer = dyeSet.densitometer(statusA)
        let densities = exposures.map { x in densitometer.densities(zip(trueCurves, peaks).map { $0.amount(at: x) / $1 }) }
        func drawn(_ singlePass: [Double]) -> [Double] {
            singlePass.map { reading.drawn(singlePassDensity: $0, baseReflectance: baseReflectance, reflection: reflection) }
        }
        let neutral = grid.indices.map { i in 0.9 * dyes[0][i] + 0.8 * dyes[1][i] + 1.1 * dyes[2][i] }
        let columns = [dyes[2], dyes[1], dyes[0]] + (drawsNeutral ? [neutral] : [])
        return stock(
            "test-paper", .reflectionPaper,
            [
                try chart(
                    .characteristic, ["log_exposure_lux_s", "red", "green", "blue"], x: exposures,
                    (0..<3).map { c in densities.map { $0[c] } }),
                try sensitivityChart(),
                try chart(
                    .spectralDyeDensity, ["wavelength_nm"] + dyeNames + (drawsNeutral ? ["visual_neutral"] : []), x: grid,
                    columns.map(drawn)),
            ])
    }

    static let standards = StandardsTables(
        statusM: responsivities([640, 540, 450]), academyPrintingDensity: responsivities([680, 545, 440]),
        rp180: responsivities([670, 530, 430]), provenance: [])

    /// Built once: the report takes seconds in a debug build.
    static let negative = Result<PaperPrintReport.Negative, any Error> { try makeNegative() }

    static func makeNegative() throws -> PaperPrintReport.Negative {
        let minimum = grid.map { 0.2 + 0.6 * (800 - $0) / 440 }
        let set = NegativeDyeSet(
            wavelengths: grid, minimumDensity: minimum, dyes: [gaussian(690, 50), gaussian(550, 35), gaussian(450, 30)])
        let exposures = (0...40).map { Double($0) / 20 }
        let densities = exposures.map { x in standards.statusM.densities(of: set.spectralDensity([0.55 * x, 0.6 * x, 0.65 * x])) }
        let film = stock(
            "test-negative", .cameraNegative,
            [
                try chart(
                    .characteristic, ["log_exposure_lux_s", "red", "green", "blue"], x: exposures,
                    (0..<3).map { c in densities.map { $0[c] } }),
                try sensitivityChart(),
                try chart(
                    .spectralDyeDensity, ["wavelength_nm"] + dyeNames + ["midscale_neutral", "minimum_density"], x: grid,
                    [set.dyes[2], set.dyes[1], set.dyes[0], set.spectralDensity([1, 1, 1]), minimum]),
            ])
        return try NegativeDyeSetReport.reconstructing(film, standards: standards, tool: "test")
    }

    static func report(
        _ paper: DigitizedStock, statusA: SpectralResponsivities = Self.statusA, reflection: PaperReflection = Self.reflection,
        dyeCurves: PaperDyeCurves? = nil
    ) throws -> PaperPrintReport {
        try PaperPrintReport.making(
            paper, negative: negative.get(), statusA: .init(responsivities: statusA, provenance: []), statusM: standards.statusM,
            reflection: reflection, dyeCurves: dyeCurves, tool: "test")
    }

    @Test func jacobianMatchesFiniteDifferences() {
        let densitometer = Self.dyeSet.densitometer(Self.statusA)
        let amounts = [1.4, 0.6, 0.9]
        let step = 1e-6
        let analytic = densitometer.jacobian(amounts)
        for k in 0..<3 {
            var (high, low) = (amounts, amounts)
            high[k] += step
            low[k] -= step
            let slopes = zip(densitometer.densities(high), densitometer.densities(low)).map { ($0 - $1) / (2 * step) }
            for channel in 0..<3 { #expect(abs(analytic[channel][k] - slopes[channel]) < 1e-6) }
        }
    }

    @Test(arguments: [[1.8, 0.4, 1.2], [0.1, 0.0, 0.05], [2.0, 2.0, 2.0]])
    func amountsAreRecoveredFromReflectionDensity(_ amounts: [Double]) throws {
        let densitometer = Self.dyeSet.densitometer(Self.statusA)
        let solved = try densitometer.amounts(forDensityAboveMinimum: densitometer.densityAboveMinimum(amounts), from: [0, 0, 0])
        #expect(zip(solved, amounts).allSatisfy { abs($0 - $1) < 1e-8 })
    }

    /// The fitted parameters are meant for the engine's own print curve.
    @Test func fittedCurveIsTheEnginesPrintCurve() throws {
        let film = try FilmModel(stock: .bundled(named: FitTool.defaultBaseStock))
        for channel in 0..<3 {
            let curve = PaperCurveFit(
                dye: .cyan, gamma: film.printGamma[channel], range: film.printRange, center: 0.25, shape: film.printShape, rms: 0,
                maxAbs: 0, anyParameterAtBound: false, termination: .exactFit)
            for x in stride(from: -2.0, through: 2, by: 0.25) {
                let engine = film.printDensity(SIMD3(repeating: x - 0.25))[channel] - film.printDmin
                #expect(abs(curve.amount(at: x) - engine) < 1e-12)
            }
        }
    }

    /// The neutral tells the readings apart, and the right one gives back the amounts the sheet was drawn from.
    @Test(arguments: PaperDyeCurves.allCases)
    func knownPaperIsRecovered(_ reading: PaperDyeCurves) throws {
        let report = try Self.report(Self.paper(reading))
        #expect(report.dyeCurves == reading && report.dyeCurvesChosenBy == .neutralCheck)
        let check = try #require(report.neutralChecks.first { $0.dyeCurves == reading })
        #expect(check.maxAbsResidual < 1e-6)
        #expect(zip(check.amounts, [0.9, 0.8, 1.1]).allSatisfy { abs($0 - $1) < 1e-5 })
        #expect(report.neutralChecks.filter { $0.dyeCurves != reading }.allSatisfy { $0.rms > 1e-3 })

        for sample in report.neutralScale {
            let expected = Self.trueCurves.map { $0.amount(at: sample.logExposure) }
            #expect(zip(sample.dyeAmounts, expected).allSatisfy { abs($0 - $1) < 1e-4 })
        }
        for (curve, expected) in zip(report.curves, Self.trueCurves) {
            #expect(curve.termination.converged && !curve.anyParameterAtBound)
            #expect(curve.maxAbs < 1e-4)
            #expect(abs(curve.gamma - expected.gamma) < 0.01 && abs(curve.center - expected.center) < 0.01)
        }
        #expect(report.curveResiduals.maxAbs.allSatisfy { $0 < 1e-3 })
        #expect(zip(report.modelMinimumDensity, report.chartMinimumDensity).allSatisfy { abs($0 - $1) < 1e-4 })
    }

    @Test func engineFormIsExactForSingleWavelengthDensities() throws {
        let report = try Self.report(Self.paper(.singlePass, statusA: Self.narrow), statusA: Self.narrow)
        #expect((report.engineForm.neutralScale.maxAbs + report.engineForm.lattice.maxAbs).allSatisfy { $0 < 1e-6 })
        for (row, wavelength) in zip(report.engineForm.matrix, [620.0, 530, 440]) {
            let i = try #require(Self.grid.firstIndex(of: wavelength))
            for (k, entry) in row.enumerated() { #expect(abs(entry - Self.dyes[k][i] / Self.peaks[k]) < 1e-6) }
        }
    }

    @Test func withoutANeutralTheReadingIsAssumedOrGiven() throws {
        let paper = try Self.paper(.singlePass, drawsNeutral: false)
        let assumed = try Self.report(paper)
        #expect(assumed.dyeCurves == .fallback && assumed.dyeCurvesChosenBy == .assumption && assumed.neutralChecks.isEmpty)
        #expect(PaperPrintSummary.text(assumed).contains("unchecked"))
        let given = try Self.report(paper, dyeCurves: .singlePass)
        #expect(given.dyeCurves == .singlePass && given.dyeCurvesChosenBy == .commandLine)
    }

    @Test(arguments: [
        (StockManifest.FilmType.printFilm, [0, 2.7, 2.68], true), (.reflectionPaper, [0, 2.7, 2.68], false),
        (.reflectionPaper, [0, 2.7, 2.66], true), (.reflectionPaper, [0.1, 0.08, 2.7], true),
    ])
    func onlyPaperMayDrawASmallFallPastItsMaximum(filmType: StockManifest.FilmType, densities: [Double], isReported: Bool) throws {
        let paper = try Self.paper(.singlePass)
        let falling = try Self.chart(
            .characteristic, ["log_exposure_lux_s", "red", "green", "blue"], x: [0, 5, 10],
            Array(repeating: densities, count: 3), pixelsPerUnit: 100)
        let findings = StockDataAudit.findings(
            for: Self.stock("t", filmType, [falling, paper.spectralSensitivity, paper.spectralDyeDensity]))
        #expect(findings.contains { $0.contains("falls to") } == isReported)
    }

    @Test func paperPrintingDensityFollowsThePapersOwnSensitivity() throws {
        let printing = try Self.report(Self.paper(.singlePass)).negative
        let engine = try #require(printing.conversions.engine)
        #expect(printing.stock == "test-negative")
        #expect(engine.neutralScale.maxAbs.allSatisfy { $0 < 0.02 })
        #expect(printing.matrixChangeFromAcademy > 0.01)
    }

    @Test func sensitivityIsPeakNormalizedAndZeroWhereUndrawn() throws {
        let chart = try Self.chart(
            .spectralSensitivity, ["wavelength_nm", "yellow_forming_layer", "magenta_forming_layer", "cyan_forming_layer"],
            x: [450, 460], [[1, 2], [0, 0], [2, 1]])
        let paper = try PaperSensitivity.responsivities(chart: chart, stock: "s", grid: [445, 450, 460, 465])
        #expect(paper.channels.allSatisfy { $0.max() == 1 && $0.first == 0 && $0.last == 0 })
        let lamp = [450.0, 460].map { PlanckianIlluminant.relativePower(nanometers: $0, kelvin: PaperSensitivity.enlargerKelvin) }
        #expect(abs(paper.channels[2][1] - lamp[0] / (10 * lamp[1])) < 1e-12)
        #expect(abs(paper.channels[1][1] - lamp[0] / lamp[1]) < 1e-12)
    }

    /// Two traced peaks with nothing drawn between them.
    @Test func sensitivityStaysZeroInAGapBetweenPeaks() throws {
        let chart = try Self.chart(
            .spectralSensitivity, ["wavelength_nm", "yellow_forming_layer", "magenta_forming_layer", "cyan_forming_layer"],
            x: [430, 435, 690, 695], Array(repeating: [1, 1, 2, 2], count: 3))
        let paper = try PaperSensitivity.responsivities(chart: chart, stock: "s", grid: [430, 432.5, 435, 440, 550, 685, 690])
        for channel in paper.channels { #expect(channel.map { $0 > 0 } == [true, true, true, false, false, false, true]) }
    }

    /// Red reaches its toe at an exposure where blue isn't drawn.
    @Test func minimumDensityComesFromTheWholeCurve() throws {
        let paper = try Self.paper(.singlePass)
        var rows = [["log_exposure_lux_s", "red", "green", "blue"]]
        let (curves, x) = (paper.characteristic.curves, paper.characteristic.curves[0].x)
        for i in x.indices { rows.append(["\(x[i])"] + curves.map { $0.name == "blue" && i < 25 ? "" : "\($0.y[i])" }) }
        let clipped = try DigitizedChart(
            kind: .characteristic, entry: paper.characteristic.entry, file: "t.csv",
            data: Data(rows.map { $0.joined(separator: ",") + "\n" }.joined().utf8))
        let report = try Self.report(
            Self.stock("test-paper", .reflectionPaper, [clipped, paper.spectralSensitivity, paper.spectralDyeDensity]))
        #expect(report.neutralScale.count == x.count - 25)
        #expect(report.chartMinimumDensity[0] == curves[0].y.min())
        #expect((report.neutralScale.first?.statusA[0] ?? 0) > 0.01)
    }

    /// 3.0 D is the glare limit; read as "above base" this chart's neutral passes it.
    @Test func impossibleReadingIsDroppedNotFatal() throws {
        let paper = try Self.paper(.reflectionIncludingBase)
        let strong = Self.dyes.map { $0.map { 2.6 * $0 } }
        func drawn(_ singlePass: [Double]) -> [Double] {
            singlePass.map {
                PaperDyeCurves.reflectionIncludingBase.drawn(
                    singlePassDensity: $0, baseReflectance: Self.baseReflectance, reflection: Self.reflection)
            }
        }
        let neutral = Self.grid.indices.map { i in strong.reduce(0) { $0 + $1[i] } }
        let chart = try Self.chart(
            .spectralDyeDensity, ["wavelength_nm"] + Self.dyeNames + ["visual_neutral"], x: Self.grid,
            [strong[2], strong[1], strong[0], neutral].map(drawn))
        let report = try Self.report(
            Self.stock("test-paper", .reflectionPaper, [paper.characteristic, paper.spectralSensitivity, chart]))
        #expect(report.dyeCurves == .reflectionIncludingBase)
        #expect(!report.neutralChecks.contains { $0.dyeCurves == .reflectionAboveBase })
    }

    @Test func closeOrPoorNeutralChecksAreInconclusive() {
        func check(_ reading: PaperDyeCurves, rms: Double, max: Double = 0.03) -> PaperPrintReport.NeutralCheck {
            .init(dyeCurves: reading, amounts: [1, 1, 1], rms: rms, maxAbsResidual: max, wavelengthOfMax: 550)
        }
        let clear = PaperPrintReport.choice(from: [check(.singlePass, rms: 0.03), check(.reflectionAboveBase, rms: 0.01)])
        #expect(clear.reading == .reflectionAboveBase && clear.choice == .neutralCheck)
        let close = PaperPrintReport.choice(from: [check(.singlePass, rms: 0.015), check(.reflectionAboveBase, rms: 0.01)])
        #expect(close.reading == .reflectionAboveBase && close.choice == .inconclusiveNeutralCheck)
        let poor = PaperPrintReport.choice(from: [check(.singlePass, rms: 0.01, max: 0.2)])
        #expect(poor.choice == .inconclusiveNeutralCheck)
    }

    @Test func onlyReflectionPapersAreAccepted() throws {
        let paper = try Self.paper(.singlePass)
        let film = Self.stock("film", .printFilm, paper.charts)
        #expect(throws: PaperPrintError.notAReflectionPaper("film")) { try Self.report(film) }
    }

    @Test func glareAboveTheSheetsBlackIsReported() throws {
        let paper = try Self.paper(.singlePass)
        #expect {
            try Self.report(paper, reflection: PaperReflection(surfaceReflectance: 0.02))
        } throws: { error in
            guard case .densityOutOfReach(_, 0.02) = error as? PaperPrintError else { return false }
            return true
        }
    }

    @Test func dyeSumCheckLeavesReflectionPapersAlone() throws {
        let chart = try Self.paper(.singlePass, statusA: Self.narrow).spectralDyeDensity
        #expect(DyeSumCheck.acceptance(chart, filmType: .reflectionPaper) == nil)
        #expect(DyeSumCheck.diagnostics(chart, filmType: .reflectionPaper).isEmpty)
    }

    // MARK: Status A and the command line

    @Test func statusAIsPinnedAndParsedLikeStatusM() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "emulsion-status-a-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let csv = Data("wavelength_nm,blue,green,red\n400,5,4,3\n410,4,5,5\n".utf8)
        let slope = #"{"below": 0.1, "above": -0.1}"#
        let slopes = Data(#"{"note": "synthetic", "blue": \#(slope), "green": \#(slope), "red": \#(slope)}"#.utf8)
        try csv.write(to: directory.appending(path: StandardsTables.statusAFile))
        try slopes.write(to: directory.appending(path: StandardsTables.statusASlopesFile))
        func manifest(_ digests: [Data]) -> StandardsManifest {
            StandardsManifest(
                formatVersion: 1,
                files: zip(StandardsTables.statusAFiles, digests).map {
                    .init(file: $0, standard: "", edition: "", table: "", source: "", sha256: DigitizedChart.sha256(of: $1))
                })
        }
        let statusA = try StandardsTables.loadStatusA(from: directory, manifest: manifest([csv, slopes]), grid: [390, 405, 420])
        #expect(statusA.provenance.map(\.file) == StandardsTables.statusAFiles)
        #expect(statusA.responsivities.name.hasPrefix("Status A"))
        for (value, expected) in zip(statusA.responsivities.channels[2], [-1.0, -0.5, -2]) { #expect(abs(log10(value) - expected) < 1e-12) }
        #expect(throws: FitError.self) { try StandardsTables.loadStatusA(from: directory, manifest: manifest([slopes, slopes])) }
    }

    /// Only where the local tables are; the peaks are ISO 5-3's 5.000 normalization.
    @Test(
        .enabled(
            if: FileManager.default.fileExists(
                atPath: StandardsTables.defaultDirectory.appending(path: StandardsTables.statusAFile).path)))
    func localStatusATableLoads() throws {
        let statusA = try StandardsTables.loadStatusA(from: StandardsTables.defaultDirectory).responsivities
        for channel in statusA.channels { #expect(abs((channel.max() ?? 0) - 1) < 1e-12) }
    }

    @Test func paperParsesEveryOption() throws {
        let command = try FitCommand(arguments: [
            "paper", "--stock", "p", "--out", "/tmp/o", "--negative", "n", "--surface-reflectance", "0.002", "--dye-curves", "singlePass",
        ])
        let shared = FitCommand.StockOptions(stock: "p", out: URL(filePath: "/tmp/o", directoryHint: .isDirectory))
        #expect(command == .paper(.init(shared: shared, negative: "n", surfaceReflectance: 0.002, dyeCurves: .singlePass)))
        #expect(try FitCommand(arguments: ["paper", "--stock", "p", "--out", "/tmp/o"]) == .paper(.init(shared: shared)))
    }

    static let badCommandLines: [([String], CommandLineError)] = [
        (
            ["--surface-reflectance", "1"],
            .numberOutOfRange(option: "--surface-reflectance", text: "1", allowed: "at least 0 and below 1")
        ),
        (
            ["--surface-reflectance", "nan"],
            .numberOutOfRange(option: "--surface-reflectance", text: "nan", allowed: "at least 0 and below 1")
        ),
        (
            ["--dye-curves", "both"],
            .invalidChoice(option: "--dye-curves", text: "both", allowed: PaperDyeCurves.allCases.map(\.rawValue))
        ),
    ]

    @Test(arguments: badCommandLines)
    func badPaperOptionThrowsItsTypedError(_ options: [String], _ expected: CommandLineError) {
        #expect(throws: expected) { try FitCommand(arguments: ["paper", "--stock", "p", "--out", "o"] + options) }
    }
}

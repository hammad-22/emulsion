import EmulsionCore
import Foundation

/// `emulsion-fit`: lists and checks the digitized datasheet data, reconstructs negative dye sets, fits the engine's
/// negative to them, and turns photo-paper and slide-film sheets into dye curves.
public enum FitTool {
    /// Written into fitted stock files and reports as `tool`.
    static let version = "0.1.0"
    static var toolName: String { "emulsion-fit \(version)" }
    /// The stock a fit starts from unless `--base` names another.
    static let defaultBaseStock = "emulsion-default"
    /// sysexits.h EX_USAGE: the command line was wrong.
    static let usageExitCode: Int32 = 64
    static let failureExitCode: Int32 = 1

    /// Runs one command line (without the program name), printing to stdout and errors to stderr.
    public static func main(arguments: [String]) -> Int32 {
        let command: FitCommand
        do {
            command = try FitCommand(arguments: arguments)
        } catch {
            printError("\(error.errorDescription ?? "")\n\n\(FitCommand.usage)")
            return usageExitCode
        }
        do {
            let outcome = try perform(command)
            print(outcome.text, terminator: "")
            return outcome.succeeded ? 0 : failureExitCode
        } catch {
            printError(describe(error))
            return failureExitCode
        }
    }

    /// - Parameters:
    ///   - environment: `EMULSION_REFERENCE_DATA`, `standardsEnvironment` `EMULSION_STANDARDS_DIR` and `home` the home
    ///     directory; passed in so tests don't depend on the machine.
    static func perform(
        _ command: FitCommand,
        environment: String? = ProcessInfo.processInfo.environment[DigitizedStock.referenceDataEnvironmentVariable],
        standardsEnvironment: String? = ProcessInfo.processInfo.environment[StandardsTables.environmentVariable],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> (text: String, succeeded: Bool) {
        let manifests = { () throws(CommandLineError) -> URL in try manifestsDirectory(command.manifestsDirectory) }
        let resolved = DigitizedStock.referenceDataDirectory(flag: command.dataDirectory, environment: environment, home: home)
        if command.dataDirectory != nil { _ = try existingDirectory(resolved) }
        let referenceData = resolved.isExistingDirectory ? resolved : nil
        let requiredReferenceData = { () throws(CommandLineError) -> URL in
            guard let referenceData else { throw .noReferenceData(resolved.path) }
            return referenceData
        }
        /// After the reference data, so a missing tracing is reported first.
        let requiredStandards = { (flag: URL?) throws(CommandLineError) -> (referenceData: URL, standards: URL) in
            let referenceData = try requiredReferenceData()
            let standards = StandardsTables.directory(flag: flag, environment: standardsEnvironment, referenceData: resolved)
            guard standards.isExistingDirectory else { throw .noStandardsDirectory(standards.path) }
            return (referenceData, standards)
        }
        switch command {
        case .help: return (FitCommand.usage + "\n", true)
        case .list: return list(try manifests(), referenceData: referenceData, tried: resolved)
        case .check: return check(try manifests(), referenceData: try requiredReferenceData())
        case .library: return library(try manifests())
        case .negative(let options):
            let local = try requiredStandards(options.shared.standards)
            return (try negative(options, in: manifests(), referenceData: local.referenceData, standards: local.standards), true)
        case .dyes(let options):
            let local = try requiredStandards(options.shared.standards)
            return (try dyes(options, in: manifests(), referenceData: local.referenceData, standards: local.standards), true)
        case .paper(let options):
            let local = try requiredStandards(options.shared.standards)
            return (try paper(options, in: manifests(), referenceData: local.referenceData, standards: local.standards), true)
        case .slide(let options):
            let local = try requiredStandards(options.shared.standards)
            return (try slide(options, in: manifests(), referenceData: local.referenceData, standards: local.standards), true)
        case .upsample(let out):
            return (try upsample(out: out), true)
        case .sensor(let out, let cameras, let showHelp):
            return try sensor(out: out, cameras: cameras, showHelp: showHelp)
        }
    }

    static func manifestsDirectory(_ given: URL?) throws(CommandLineError) -> URL {
        guard let directory = given ?? DigitizedStock.bundledManifestsDirectory else { throw .noBundledData }
        return try existingDirectory(directory)
    }

    private static func existingDirectory(_ directory: URL) throws(CommandLineError) -> URL {
        guard directory.isExistingDirectory else {
            throw .noSuchDirectory(directory.path)
        }
        return directory
    }

    // MARK: Commands

    /// Manifests alone give the stocks and curve names; reference data adds each curve's sample count. A stock that
    /// doesn't load is reported and the listing goes on; the command then fails, like `check`.
    /// - Parameter tried: where the reference data was looked for, named when it isn't there.
    private static func list(_ directory: URL, referenceData: URL?, tried: URL) -> (text: String, succeeded: Bool) {
        var lines: [String] = []
        var succeeded = true
        for id in DigitizedStock.availableIDs(in: directory) {
            do throws(FitError) {
                let manifest = try StockManifest.load(id: id, from: directory)
                lines.append("\(id): \(manifest.source.document), \(manifest.source.revision)")
                if let referenceData {
                    do throws(FitError) {
                        for chart in try DigitizedStock.load(id: id, from: directory, referenceData: referenceData).charts {
                            let curves = chart.curves.map { "\($0.name) (\($0.x.count))" }.joined(separator: ", ")
                            lines.append("  \(chart.kind.rawValue): \(curves)")
                        }
                    } catch {
                        lines.append("  FAILED to load: \(error.errorDescription ?? "")")
                        succeeded = false
                    }
                } else {
                    lines += manifestCurves(manifest)
                }
            } catch {
                lines.append("\(id): FAILED to load: \(error.errorDescription ?? "")")
                succeeded = false
            }
        }
        if lines.isEmpty { return ("No digitized stocks in \(directory.path).\n", true) }
        if referenceData == nil {
            lines.append(
                "(no reference data at \(tried.path): pass --data <dir> or set \(DigitizedStock.referenceDataEnvironmentVariable) "
                    + "for sample counts)")
        }
        return (lines.joined(separator: "\n") + "\n", succeeded)
    }

    /// Each chart's curve names from the manifest, in CSV column order.
    private static func manifestCurves(_ manifest: StockManifest) -> [String] {
        DigitizedChart.Kind.allCases.compactMap { kind in
            guard let chart = manifest.charts[kind.rawValue] else { return nil }
            let columns = kind.acceptedHeaders.flatMap { $0.dropFirst() }
            let curves = chart.curves.keys.sorted {
                (columns.firstIndex(of: $0) ?? .max, $0) < (columns.firstIndex(of: $1) ?? .max, $1)
            }
            return "  \(kind.rawValue): \(curves.joined(separator: ", "))"
        }
    }

    /// Fails only on data that doesn't load or doesn't pass the audit; the dye-sum misfit is a measurement, reported.
    private static func check(_ directory: URL, referenceData: URL) -> (text: String, succeeded: Bool) {
        var lines: [String] = []
        var succeeded = true
        let ids = DigitizedStock.availableIDs(in: directory)
        if ids.isEmpty {
            lines.append("No digitized stocks in \(directory.path).")
            succeeded = false
        }
        var dyeRows: [String] = []
        for id in ids {
            let stock: DigitizedStock
            do {
                stock = try DigitizedStock.load(id: id, from: directory, referenceData: referenceData)
            } catch {
                lines.append("\(id): FAILED to load: \(error.errorDescription ?? "")")
                succeeded = false
                continue
            }
            let findings = StockDataAudit.findings(for: stock)
            succeeded = succeeded && findings.isEmpty
            lines.append("\(id): \(findings.isEmpty ? "data OK" : "\(findings.count) audit findings")")
            lines += findings.map { "  \($0)" }
            let chart = stock.spectralDyeDensity
            let filmType = stock.manifest.filmType
            if let acceptance = DyeSumCheck.acceptance(chart, filmType: filmType) {
                dyeRows.append(dyeRow(id, "ACCEPTANCE", acceptance, isAcceptance: true))
                dyeRows += DyeSumCheck.diagnostics(chart, filmType: filmType).map {
                    dyeRow(id, "diagnostic: \($0.label)", $0.check, isAcceptance: false)
                }
            } else {
                let reason =
                    filmType == .reflectionPaper
                    ? "reflection paper, see emulsion-fit paper" : "no neutral drawn beside separate dye spectra to compare"
                dyeRows.append("\(id): \(reason)")
            }
        }
        lines += [
            "", "Dye sum vs neutral (residual = neutral − Σ a·dye; MOV-17 target max |residual| ≤ \(DyeSumCheck.targetMaxResidual) D)",
            "Acceptance: negatives compare neutral − minimum_density (dyes are drawn D-min subtracted); print and slide films compare",
            "their visual neutral over 400–700 nm. Diagnostic rows are reported, not judged.",
            "stock                    row                             nm        a_Y    a_M    a_C    RMS     mean r   max|r|  at nm  target",
        ]
        lines += dyeRows
        return (lines.joined(separator: "\n") + "\n", succeeded)
    }

    private static func dyeRow(_ id: String, _ label: String, _ check: DyeSumCheck, isAcceptance: Bool) -> String {
        let scales = check.scales.map { String(format: "%.3f", $0) }.joined(separator: "  ")
        let span = String(format: "%.0f–%.0f", check.wavelengths.first ?? .nan, check.wavelengths.last ?? .nan)
        let verdict = isAcceptance ? (check.meetsTarget ? "met" : "MISSED") : "—"
        return id.padding(toLength: 25, withPad: " ", startingAt: 0) + label.padding(toLength: 32, withPad: " ", startingAt: 0)
            + span.padding(toLength: 10, withPad: " ", startingAt: 0) + scales
            + String(format: "  %.4f  %+.4f  %.4f  %3.0f    ", check.rms, check.meanResidual, check.maxAbsResidual, check.wavelengthOfMax)
            + verdict
    }

    private static func negative(_ options: FitCommand.NegativeOptions, in directory: URL, referenceData: URL, standards: URL) throws
        -> String
    {
        let standards = try StandardsTables.load(from: standards)
        let stock = try DigitizedStock.load(id: options.shared.stock, from: directory, referenceData: referenceData)
        let report = try NegativeFitReport.fitting(
            stock, standards: standards, midGrayLogExposure: options.midGrayLogExposure, tool: toolName)
        let fitted = try FittedStock.make(base: baseStock(options.base), report: report, fitDate: options.fitDate, name: options.name)

        let fittingReport = try FittingReport(report, fitted: fitted)

        let out = options.shared.out
        try createDirectory(out)
        try write(fitted.encoded(), to: out.appending(path: "\(stock.id).stock.json"))
        try write(fittingReport.reportJSON(), to: out.appending(path: "\(stock.id).\(FittingReport.committedFileName)"))
        try write(
            Data(FittingReportSummary.text(fittingReport).utf8),
            to: out.appending(path: "\(stock.id).\(FittingReport.committedSummaryFileName)"))
        try write(report.reportJSON(), to: out.appending(path: "\(stock.id).negative-fit.json"))
        try write(Data(report.plotTable().utf8), to: out.appending(path: "\(stock.id).negative-fit.csv"))
        let failures = try libraryFailures(fittingReport, manifest: stock.manifest)
        var wrote =
            "\nLibrary checks: \(failures.isEmpty ? "passed" : "FAILED"), see \(stock.id).\(FittingReport.committedSummaryFileName)\n"
            + failures.map { "  \($0)\n" }.joined()
            + "Wrote \(stock.id).stock.json, .fitting-report.json, .fitting-report.md, .negative-fit.json, .negative-fit.csv to "
            + "\(out.path)\n"
        if let bundledDefault = options.bundledDefault {
            guard failures.isEmpty else { throw NegativeFitError.failsLibraryChecks(stock.id, failures) }
            try write(FittedStock.bundledDefault(from: fitted).encoded(), to: bundledDefault)
            wrote += "Wrote the bundled default to \(bundledDefault.path)\n"
        }
        return NegativeFitSummary.text(report) + wrote
            + "negative-fit.json and negative-fit.csv contain traced samples: keep them out of the repository. The stock and "
            + "fitting-report files have fitted numbers only.\n"
    }

    /// Why `StockLibraryGate` would refuse a stock made from this fit; the bundled default isn't written from one it refuses.
    static func libraryFailures(_ report: FittingReport, manifest: StockManifest) throws(FitError) -> [String] {
        try report.checks.filter { !$0.passed }.map(\.name)
            + StockLibraryGate.outdatedInputs(report, manifest: manifest, standards: .bundled())
    }

    /// Needs no local data: the committed reports hold every number the gate uses.
    private static func library(_ directory: URL) -> (text: String, succeeded: Bool) {
        let entries = StockLibraryGate.shippedStocks(reportsIn: directory)
        let lines = entries.flatMap { entry in
            ["\(entry.name): \(entry.problems.isEmpty ? "passing fitting report (\(entry.report ?? ""))" : "FAILED")"]
                + entry.problems.map { "  \($0)" }
        }
        return (lines.joined(separator: "\n") + "\n", !entries.isEmpty && entries.allSatisfy(\.problems.isEmpty))
    }

    private static func dyes(_ options: FitCommand.DyesOptions, in directory: URL, referenceData: URL, standards: URL) throws -> String {
        let standards = try StandardsTables.load(from: standards)
        let stock = try DigitizedStock.load(id: options.shared.stock, from: directory, referenceData: referenceData)
        let prior = try options.priorStock.map { id in
            try CompositeDyeReconstruction.DyePrior(stock: DigitizedStock.load(id: id, from: directory, referenceData: referenceData))
        }
        let report = try NegativeDyeSetReport.making(
            stock, standards: standards, tool: toolName, dyePrior: prior, maxWavelengthShiftNm: options.maxWavelengthShiftNm)
        let summary = NegativeDyeSetSummary.text(report)
        try createDirectory(options.shared.out)
        try write(report.reportJSON(), to: options.shared.out.appending(path: "\(stock.id).dye-set.json"))
        try write(Data(summary.utf8), to: options.shared.out.appending(path: "\(stock.id).dye-set.md"))
        try write(Data(report.neutralScaleTable().utf8), to: options.shared.out.appending(path: "\(stock.id).neutral-scale.csv"))
        return summary + "\nWrote \(stock.id).dye-set.json, .dye-set.md, .neutral-scale.csv to \(options.shared.out.path)\n"
    }

    private static func paper(_ options: FitCommand.PaperOptions, in directory: URL, referenceData: URL, standards: URL) throws
        -> String
    {
        let statusA = try StandardsTables.loadStatusA(from: standards)
        let tables = try StandardsTables.load(from: standards)
        let paper = try DigitizedStock.load(id: options.shared.stock, from: directory, referenceData: referenceData)
        let negative = try DigitizedStock.load(id: options.negative, from: directory, referenceData: referenceData)
        let report = try PaperPrintReport.making(
            paper, negative: NegativeDyeSetReport.reconstructing(negative, standards: tables, tool: toolName), statusA: statusA,
            statusM: tables.statusM, reflection: PaperReflection(surfaceReflectance: options.surfaceReflectance),
            dyeCurves: options.dyeCurves, tool: toolName)
        let summary = PaperPrintSummary.text(report)
        let out = options.shared.out
        try createDirectory(out)
        try write(report.reportJSON(), to: out.appending(path: "\(paper.id).paper-print.json"))
        try write(Data(summary.utf8), to: out.appending(path: "\(paper.id).paper-print.md"))
        return summary + "\nWrote \(paper.id).paper-print.json, .paper-print.md to \(out.path)\n"
            + "The JSON report contains traced samples: keep it out of the repository.\n"
    }

    private static func slide(_ options: FitCommand.SlideOptions, in directory: URL, referenceData: URL, standards: URL) throws
        -> String
    {
        let statusA = try StandardsTables.loadStatusA(from: standards)
        let film = try DigitizedStock.load(id: options.shared.stock, from: directory, referenceData: referenceData)
        let report = try SlideFilmReport.making(film, statusA: statusA, midGrayLogExposure: options.midGrayLogExposure, tool: toolName)
        let summary = SlideFilmSummary.text(report)
        let out = options.shared.out
        try createDirectory(out)
        try write(report.reportJSON(), to: out.appending(path: "\(film.id).slide-film.json"))
        try write(Data(summary.utf8), to: out.appending(path: "\(film.id).slide-film.md"))
        try write(report.parameters.reportJSON(), to: out.appending(path: "\(film.id).slide-parameters.json"))
        return summary + "\nWrote \(film.id).slide-film.json, .slide-film.md, .slide-parameters.json to \(out.path)\n"
            + "slide-film.json contains traced samples: keep it out of the repository. slide-parameters.json has fitted numbers only.\n"
    }

    private static func upsample(out: URL?) throws -> String {
        let (report, timingMarkdown) = UpsamplingComparison.runWithTiming()
        let summary = report.markdownSummary()
        guard let out else { return summary + timingMarkdown }
        try createDirectory(out)
        try write(report.reportJSON(), to: out.appending(path: "upsampling-comparison.json"))
        try write(Data(summary.utf8), to: out.appending(path: "upsampling-comparison.md"))
        return summary + timingMarkdown
            + "\nWrote upsampling-comparison.json and upsampling-comparison.md to \(out.path)\n"
    }

    /// The goal set for the grating on simulated captures (MOV-207).
    private static let maximumGratingSelfCheckError = 0.03

    private static func sensor(out: URL?, cameras: URL?, showHelp: Bool) throws -> (String, Bool) {
        if showHelp {
            let help = """
                Usage:
                  emulsion-fit sensor [--out <dir>] [--cameras <dir>] [--help]

                Checks the camera spectral sensitivity (CSS) solvers on a synthetic camera (MOV-207). It does not read
                real captures or DNG files yet.
                  1. Diffraction grating plus DNG ColorMatrix1/2, which fix the grating's unknown efficiency.
                  2. DNG ColorMatrix1/2 alone, over a synthetic camera basis.

                --cameras <dir> also scores both on simulated captures of measured cameras: a local folder of JSON files in
                the layout of AcademySoftwareFoundation/rawtoaces-data, each declaring Apache-2.0. Only error figures are
                printed. Keep the files and their values out of the repository.

                When --out <dir> is provided, writes deterministic sensor-css-profile.json and sensor-css-summary.md.

                """
            return (help, true)
        }
        let grid = SpectralGrid.standard
        guard
            let basis = SensorCSSEstimator.buildBasis(
                grid: grid, cameras: SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid))
        else {
            throw FitError.solverFailed("Failed to build synthetic camera CSS basis.")
        }
        let truth = SensorCSSEstimator.syntheticUnevenCamera(grid: grid)
        let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid)
        let eta = grid.normalizedCoordinates.map { u in 0.85 + 0.15 * cos(Double.pi * u) + 0.08 * sin(2 * Double.pi * u) }
        let observed = truth.map { ch in zip(zip(lamp, eta), ch).map { $0.0.0 * $0.0.1 * $0.1 } }
        let matrixObs = [PlanckianIlluminant.cieAKelvin, PlanckianIlluminant.daylightCCT].compactMap { kelvin in
            SensorCSSEstimator.simulateDNGColorMatrix(camera: truth, grid: grid, illuminantKelvin: kelvin)
                .map { SensorCSSEstimator.MatrixObservation(illuminantKelvin: kelvin, colorMatrix: $0) }
        }
        guard
            let estimated = SensorCSSEstimator.estimateFromGrating(
                lampSPD: lamp, observed: observed, matrices: matrixObs, grid: grid, cameraModel: "synthetic-bayer-camera"
            )
        else {
            throw FitError.solverFailed("Grating CSS solver found no solution that agrees with the ColorMatrix tags.")
        }
        let gratingRE = SensorCSSEstimator.relativeSpectralError(
            estimated: [estimated.red, estimated.green, estimated.blue], truth: truth)

        guard
            let matrixEstimated = SensorCSSEstimator.estimateFromColorMatrices(
                observations: matrixObs, basis: basis, cameraModel: "synthetic-bayer-camera"
            )
        else {
            throw FitError.solverFailed("DNG ColorMatrix fallback CSS solver failed to converge.")
        }
        let matrixRE = SensorCSSEstimator.relativeSpectralError(
            estimated: [matrixEstimated.red, matrixEstimated.green, matrixEstimated.blue], truth: truth)

        let averageRE = SensorCSSEstimator.averageShapeError(basis: basis, truth: truth)
        let passed = gratingRE < maximumGratingSelfCheckError && matrixRE < averageRE

        let profile = SensorCSSProfile(
            cameraModel: estimated.cameraModel,
            method: estimated.method,
            wavelengthsNanometers: estimated.wavelengthsNanometers,
            red: estimated.red,
            green: estimated.green,
            blue: estimated.blue,
            relativeSpectralError: gratingRE,
            channelRMSResiduals: estimated.channelRMSResiduals,
            inputSHA256: estimated.inputSHA256,
            provenance: estimated.provenance
        )
        var summary = String(
            format:
                "# Sensor CSS Self-Check (MOV-207)\n\nOne fixed synthetic camera: these errors say nothing about other cameras or a real sensor.\n\n"
                + "- Grating solver (`%@`): relative spectral error %.4f (%.2f%%) · Input SHA-256 `%@`\n"
                + "- DNG ColorMatrix1/2 fallback (`%@`): relative spectral error %.4f (%.2f%%)\n"
                + "- Average camera's shapes with ideal channel gains: %.4f (%.2f%%)\n"
                + "- Result: %@ (grating under %.0f%%, fallback better than the average camera's shapes)\n",
            profile.method.rawValue, gratingRE, gratingRE * 100, profile.inputSHA256,
            matrixEstimated.method.rawValue, matrixRE, matrixRE * 100,
            averageRE, averageRE * 100, passed ? "pass" : "FAIL", maximumGratingSelfCheckError * 100
        )
        if let cameras {
            summary += "\n" + (try SensorCSSValidation(cameras: MeasuredCamera.load(from: cameras))).markdown()
        }
        guard let out else { return (summary, passed) }
        try createDirectory(out)
        try write(profile.reportJSON(), to: out.appending(path: "sensor-css-profile.json"))
        try write(Data(summary.utf8), to: out.appending(path: "sensor-css-summary.md"))
        return (summary + "\nWrote sensor-css-profile.json and sensor-css-summary.md to \(out.path)\n", passed)
    }

    private static func createDirectory(_ url: URL) throws(NegativeFitError) {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw .writeFailed(path: url.path, reason: error.localizedDescription)
        }
    }

    private static func baseStock(_ url: URL?) throws -> FilmStock {
        guard let url else { return try FilmStock.bundled(named: defaultBaseStock) }
        do {
            return try FilmStock(data: Data(contentsOf: url))
        } catch {
            throw NegativeFitError.invalidBaseStock(path: url.path, reason: describe(error))
        }
    }

    private static func write(_ data: Data, to url: URL) throws(NegativeFitError) {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw .writeFailed(path: url.path, reason: error.localizedDescription)
        }
    }

    /// Description plus failure reason, so engine errors keep their developer detail here.
    static func describe(_ error: any Error) -> String {
        guard let error = error as? any LocalizedError else { return String(describing: error) }
        return [error.errorDescription, error.failureReason].compactMap { $0 }.joined(separator: " ")
    }

    private static func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

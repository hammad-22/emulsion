import EmulsionCore
import Foundation
import Testing
import simd

@testable import EmulsionFit

/// The per-stock fitting report and the library gate (MOV-110).
struct FittingReportTests {
    static let directory = DigitizedStock.bundledManifestsDirectory
    static let daylight = FittedStock.defaultSourceStock

    static func committed(_ id: String) throws -> FittingReport {
        let directory = try #require(directory)
        return try #require(try FittingReport.committed(id, in: directory), "\(id) has no \(FittingReport.committedFileName)")
    }

    // MARK: The library

    @Test func theGateSeesEveryStockAPhotoCanUse() {
        #expect(FilmStock.bundledNames == ["emulsion-default", "tungsten-500"])
    }

    /// The gate: a stock can't ship without a passing report on that very stock.
    @Test(arguments: FilmStock.bundledNames)
    func everyShippedStockHasAPassingFittingReport(_ name: String) throws {
        let directory = try #require(Self.directory)
        let entry = try #require(StockLibraryGate.shippedStocks(reportsIn: directory).first { $0.name == name })
        #expect(entry.problems.isEmpty, "\(entry.problems)")
        #expect(entry.report != nil)
    }

    @Test func libraryCommandNeedsNoLocalData() throws {
        let command = try FitCommand(arguments: ["library"])
        #expect(command == .library(manifests: nil))
        let missing = FitCommandTests.missingData
        let outcome = try FitTool.perform(command, environment: missing, standardsEnvironment: missing, home: FitCommandTests.home)
        #expect(outcome.succeeded, "\(outcome.text)")
    }

    @Test func libraryCommandFailsWithoutReports() throws {
        let empty = FileManager.default.temporaryDirectory.appending(path: "emulsion-fit-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        let outcome = try FitTool.perform(.library(manifests: empty))
        #expect(!outcome.succeeded)
        #expect(outcome.text.contains("no fitting report"))
    }

    // MARK: Committed reports

    @Test(arguments: NegativeFitTests.negatives)
    func committedPageIsTheReportsOwnSummary(_ id: String) throws {
        let page = try #require(Self.directory).appending(path: "\(id)/\(FittingReport.committedSummaryFileName)")
        #expect(try String(contentsOf: page, encoding: .utf8) == FittingReportSummary.text(Self.committed(id)))
    }

    /// Traced curves are never published. The longest list a report needs is a layer's six parameters; a longer one could be samples.
    @Test(arguments: NegativeFitTests.negatives)
    func committedReportHoldsNoTracedSamples(_ id: String) throws {
        let file = try #require(Self.directory).appending(path: "\(id)/\(FittingReport.committedFileName)")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        #expect(Self.longestList(json) <= 6)
        #expect(!Self.keys(json).contains("samples"))
    }

    private static func longestList(_ json: Any) -> Int {
        switch json {
        case let list as [Any]: max(list.count, list.map(longestList).max() ?? 0)
        case let object as [String: Any]: object.values.map(longestList).max() ?? 0
        default: 0
        }
    }

    private static func keys(_ json: Any) -> Set<String> {
        switch json {
        case let list as [Any]: list.reduce(into: []) { $0.formUnion(keys($1)) }
        case let object as [String: Any]: object.values.reduce(into: Set(object.keys)) { $0.formUnion(keys($1)) }
        default: []
        }
    }

    /// The committed report is what `emulsion-fit negative --fit-date 2026-11-12` writes from the pinned tracing.
    @Test(.enabled(if: NegativeFitTests.hasData), arguments: NegativeFitTests.negatives)
    func refittingReproducesTheCommittedReport(_ id: String) throws {
        let fit = try NegativeFitTests.report(id)
        let base = try FilmStock.bundled(named: FitTool.defaultBaseStock)
        let report = try FittingReport(fit, fitted: FittedStock.make(base: base, report: fit, fitDate: "2026-11-12"))
        let differences = try NegativeFitTests.differences(
            JSONSerialization.jsonObject(with: report.reportJSON()), JSONSerialization.jsonObject(with: Self.committed(id).reportJSON()))
        #expect(differences.isEmpty, "\(differences)")
    }

    // MARK: What the gate refuses

    /// The committed daylight report with its JSON changed by `edit`.
    private static func edited(_ edit: (inout [String: Any]) throws -> Void) throws -> FittingReport {
        var json = try #require(JSONSerialization.jsonObject(with: committed(daylight).reportJSON()) as? [String: Any])
        try edit(&json)
        return try JSONDecoder().decode(FittingReport.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// The committed daylight report with its green layer changed by `edit`.
    private static func editedGreen(_ edit: (inout [String: Any]) -> Void) throws -> FittingReport {
        try edited { json in
            var layers = try #require(json["layers"] as? [[String: Any]])
            edit(&layers[1])
            json["layers"] = layers
        }
    }

    private static func problems(_ report: FittingReport?) throws -> [String] {
        try StockLibraryGate.problems(FilmStock.bundled(named: FitTool.defaultBaseStock), report: report)
    }

    @Test func aStockWithoutAReportIsRefused() throws {
        #expect(try Self.problems(nil).count == 1)
        var handTuned = try FilmStock.bundled(named: FitTool.defaultBaseStock)
        handTuned.provenance.sourceSHA256 = nil
        #expect(try StockLibraryGate.report(for: handTuned, in: #require(Self.directory)) == nil)
    }

    @Test func aPoorFitIsRefused() throws {
        let report = try Self.editedGreen { green in
            var statusM = green["statusM"] as? [String: Any] ?? [:]
            statusM["rms"] = 0.031
            green["statusM"] = statusM
        }
        #expect(try Self.problems(report).map { $0.prefix(9) } == ["Fit error"])
        let manifest = try StockManifest.load(id: Self.daylight, from: #require(Self.directory))
        #expect(try FitTool.libraryFailures(report, manifest: manifest) == ["Fit error, Status M RMS (D)"])
        #expect(FittingReportSummary.text(report).contains("**FAILS**"))
    }

    /// These change colors and leave the gray scale alone.
    @Test func aColorChangeSinceTheReportIsRefused() throws {
        let shipped = try FilmStock.bundled(named: FitTool.defaultBaseStock)
        var stocks = [shipped, shipped]
        stocks[0].negative.sensitivity = simd_double3x3(rows: [SIMD3(1.5, -0.3, -0.2), SIMD3(0, 1, 0), SIMD3(0, 0, 1)])
        stocks[1].rendering.halationGreenShare = 0.03
        for stock in stocks {
            let problems = try StockLibraryGate.problems(stock, report: Self.committed(Self.daylight))
            #expect(problems == ["its sensitivities, print or rendering aren't the reported ones."])
        }
    }

    @Test func aPrintChangeSinceTheReportIsRefused() throws {
        var stock = try FilmStock.bundled(named: FitTool.defaultBaseStock)
        stock.print.dyes = matrix_identity_double3x3
        let problems = try StockLibraryGate.problems(stock, report: Self.committed(Self.daylight))
        #expect(problems.contains("its sensitivities, print or rendering aren't the reported ones."))
    }

    @Test(arguments: [("neutralScale", "maxAbs"), ("lattice", "rms")])
    func aPoorPrintingDensityFitIsRefused(_ set: String, _ statistic: String) throws {
        let report = try Self.edited { json in
            var conversion = try #require(json["printingDensity"] as? [String: Any])
            var residuals = try #require(conversion[set] as? [String: Any])
            residuals[statistic] = [0.001, 0.031, 0.001]
            conversion[set] = residuals
            json["printingDensity"] = conversion
        }
        #expect(report.checks.filter { !$0.passed }.map { $0.name.prefix(16) } == ["Printing-density"])
    }

    @Test(.enabled(if: NegativeFitTests.hasData))
    func theBundledDefaultIsNotWrittenFromAFitTheGateRefuses() throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "emulsion-fit-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: out) }
        let defaultFile = out.appending(path: "default.json")
        let command = try FitCommand(arguments: [
            "negative", "--stock", Self.daylight, "--out", out.path, "--mid-gray-log-exposure", "-1.31",
            "--bundled-default", defaultFile.path,
        ])
        let problem = "its fit puts mid-gray at another exposure than the manifest."
        #expect(throws: NegativeFitError.failsLibraryChecks(Self.daylight, [problem])) { try FitTool.perform(command) }
        #expect(!FileManager.default.fileExists(atPath: defaultFile.path))
    }

    @Test func anUnsettledOrBoundedOrEmptyFitIsRefused() throws {
        #expect(try !Self.editedGreen { $0["converged"] = false }.passes)
        #expect(try !Self.editedGreen { $0["parametersOnBounds"] = ["toeWidth"] }.passes)
        let empty = try Self.editedGreen { green in
            var statusM = green["statusM"] as? [String: Any] ?? [:]
            statusM["sampleCount"] = 0
            green["statusM"] = statusM
        }
        #expect(!empty.passes)
        #expect(try !Self.edited { $0["layers"] = [] }.passes)
    }

    @Test func anotherStocksReportIsRefused() throws {
        let problems = try Self.problems(Self.committed("kodak-vision3-500t-5219"))
        #expect(problems.contains("the report is on other traced curves."))
        #expect(problems.contains("its gamma isn't the reported fit."))
        #expect(problems.contains("its printing-density matrix isn't the reported fit."))
    }

    /// The print gammas follow from the fit, so another build of the tool writes other last digits.
    @Test func lastDigitsOfThePrintGammaDoNotMatter() throws {
        var stock = try FilmStock.bundled(named: FitTool.defaultBaseStock)
        stock.print.gamma.y += 1e-13
        #expect(try StockLibraryGate.problems(stock, report: Self.committed(Self.daylight)).isEmpty)
    }

    /// What the gate says about the inputs of `report` against the committed manifests.
    private static func outdatedInputs(_ report: FittingReport) throws -> [String] {
        let manifest = try StockManifest.load(id: daylight, from: #require(directory))
        return try StockLibraryGate.outdatedInputs(report, manifest: manifest, standards: .bundled())
    }

    @Test(arguments: ["characteristicSHA256": "characteristic", "spectralDyeDensitySHA256": "spectralDyeDensity"])
    func aFitOnAnotherTracingIsRefused(_ digest: String, _ chart: String) throws {
        let older = try Self.edited { $0[digest] = String(repeating: "0", count: 64) }
        #expect(try Self.outdatedInputs(older) == ["its fit is on another tracing of the \(chart) chart."])
    }

    @Test func aFitWithAnotherAnchorOrStandardsTableIsRefused() throws {
        #expect(try Self.outdatedInputs(Self.committed(Self.daylight)).isEmpty)
        let anchor = try Self.edited { $0["midGrayLogExposure"] = -1.31 }
        #expect(try Self.outdatedInputs(anchor) == ["its fit puts mid-gray at another exposure than the manifest."])
        let table = try Self.edited { json in
            var standards = try #require(json["standards"] as? [[String: Any]])
            standards[0]["sha256"] = String(repeating: "0", count: 64)
            json["standards"] = standards
        }
        #expect(try Self.outdatedInputs(table) == ["its fit used another version of \(table.standards[0].file)."])
    }

    /// Changing the print after the report was written tints the grays: the report no longer describes the stock.
    @Test func aStockChangedSinceItsReportIsRefused() throws {
        var stock = try FilmStock.bundled(named: FitTool.defaultBaseStock)
        stock.print.gamma.x *= 1.05
        let problems = try StockLibraryGate.problems(stock, report: Self.committed(Self.daylight))
        #expect(problems == ["its sensitivities, print or rendering aren't the reported ones.", "its gray scale isn't the reported one."])
        #expect(try GrayScale(FilmModel(stock: stock)).largestSpread >= FittingReport.maximumGraySpread)
    }

    /// The gray scale is the timed print's: how a stock is looked at (MOV-214) doesn't untime it.
    @Test func aViewingDoesNotChangeTheGrayScale() throws {
        var stock = try FilmStock.bundled(named: FitTool.defaultBaseStock)
        let plain = GrayScale(try FilmModel(stock: stock))
        stock.viewing = FilmStock.Viewing(flareAmbient: 0.0016, surroundGamma: 0.8)
        #expect(GrayScale(try FilmModel(stock: stock)) == plain)
    }
}

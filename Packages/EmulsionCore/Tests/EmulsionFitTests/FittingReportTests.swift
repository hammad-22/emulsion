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

    /// Traced curves are never published: beyond three layers or channels, a list of numbers would be one.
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
        #expect(throws: NegativeFitError.failsLibraryChecks(Self.daylight, ["Fit error, Status M RMS (D)"])) {
            try FitTool.requirePassing(report)
        }
        #expect(FittingReportSummary.text(report).contains("**FAILS**"))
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

    /// Changing the print after the report was written tints the grays: the report no longer describes the stock.
    @Test func aStockChangedSinceItsReportIsRefused() throws {
        var stock = try FilmStock.bundled(named: FitTool.defaultBaseStock)
        stock.print.gamma.x *= 1.05
        let problems = try StockLibraryGate.problems(stock, report: Self.committed(Self.daylight))
        #expect(problems == ["its gray scale isn't the reported one: the print or rendering changed since the report."])
        #expect(try GrayScale(FilmModel(stock: stock)).largestSpread >= FittingReport.maximumGraySpread)
    }
}

import EmulsionCore
import Foundation
import simd

/// Whether each stock the engine ships has a passing `FittingReport` with that stock's own parameters (MOV-110); the light
/// it is balanced for (`colorBalanceKelvin`) isn't in the report. A test runs it
/// on every shipped stock, so a stock without one can't be merged.
enum StockLibraryGate {
    /// Debug and release builds, and compiler versions, differ in the last digits.
    static let tolerance = 1e-9

    struct Entry: Sendable, Equatable {
        let name: String
        /// The datasheet stock whose report was used.
        let report: String?
        let problems: [String]
    }

    static func shippedStocks(reportsIn directory: URL) -> [Entry] {
        FilmStock.bundledNames.map { name in
            do {
                let stock = try FilmStock.bundled(named: name)
                let report = try report(for: stock, in: directory)
                let outdated =
                    try report.map {
                        try outdatedInputs($0, manifest: .load(id: $0.stock, from: directory), standards: .bundled())
                    } ?? []
                return Entry(name: name, report: report?.stock, problems: problems(stock, report: report) + outdated)
            } catch {
                return Entry(name: name, report: nil, problems: [FitTool.describe(error)])
            }
        }
    }

    /// Shipped stocks name no datasheet (MOV-92); the digest of the traced curves leads to the report.
    static func report(for stock: FilmStock, in directory: URL) throws(FitError) -> FittingReport? {
        guard let digest = stock.provenance.sourceSHA256 else { return nil }
        for id in DigitizedStock.availableIDs(in: directory) {
            if let report = try FittingReport.committed(id, in: directory), report.characteristicSHA256 == digest { return report }
        }
        return nil
    }

    /// A chart, exposure anchor or standards table corrected since the fit leaves its numbers out of date.
    static func outdatedInputs(_ report: FittingReport, manifest: StockManifest, standards: StandardsManifest) -> [String] {
        var problems = [("characteristic", report.characteristicSHA256), ("spectralDyeDensity", report.spectralDyeDensitySHA256)]
            .filter { chart, digest in manifest.charts[chart]?.sha256 != digest }
            .map { chart, _ in "its fit is on another tracing of the \(chart) chart." }
        if manifest.charts["characteristic"]?.cameraStops?.stopZeroLogExposure != report.midGrayLogExposure {
            problems.append("its fit puts mid-gray at another exposure than the manifest.")
        }
        problems += report.standards.filter { standards.entry($0.file)?.sha256 != $0.sha256 }
            .map { "its fit used another version of \($0.file)." }
        return problems
    }

    static func problems(_ stock: FilmStock, report: FittingReport?) -> [String] {
        guard let report else { return ["no fitting report for the data it was fitted to."] }
        var problems = report.checks.filter { !$0.passed }.map { "\($0.name): \($0.result); required: \($0.requirement)." }
        if stock.provenance.sourceSHA256 != report.characteristicSHA256 { problems.append("the report is on other traced curves.") }
        let negative = stock.negative
        let curves = [
            ("gamma", negative.gamma), ("toeExposure", negative.toeExposure), ("toeWidth", negative.toeWidth),
            ("shoulderExposure", negative.shoulderExposure), ("shoulderWidth", negative.shoulderWidth),
        ]
        for (name, shipped) in curves where !matches(shipped, report.layers.map { $0.value(name) }) {
            problems.append("its \(name) isn't the reported fit.")
        }
        let rows = report.printingDensity.matrix
        let shippedRows = negative.printingDensity.transpose
        if rows.count != 3 || !(0..<3).allSatisfy({ matches(shippedRows[$0], rows[$0]) }) {
            problems.append("its printing-density matrix isn't the reported fit.")
        }
        var notFitted = report.notFitted
        let gamma = notFitted.print.gamma
        if matches(stock.print.gamma, [gamma.x, gamma.y, gamma.z]) { notFitted.print.gamma = stock.print.gamma }
        if FittingReport.NotFitted(stock) != notFitted {
            problems.append("its sensitivities, print or rendering aren't the reported ones.")
        }
        do {
            let grayScale = try GrayScale(FilmModel(stock: stock))
            if !grayScale.matches(report.grayScale, tolerance: tolerance) {
                problems.append("its gray scale isn't the reported one.")
            }
        } catch {
            problems.append(FitTool.describe(error))
        }
        return problems
    }

    private static func matches(_ shipped: SIMD3<Double>, _ reported: [Double?]) -> Bool {
        reported.count == 3 && (0..<3).allSatisfy { index in reported[index].map { abs(shipped[index] - $0) <= tolerance } ?? false }
    }
}

extension GrayScale {
    fileprivate func matches(_ other: GrayScale, tolerance: Double) -> Bool {
        let values: [KeyPath<GrayScale, Double>] = [
            \.midGrayError, \.largestSpread, \.smallestDyeAmountRise, \.smallestPrintingDensityRise, \.smallestPrintRise,
        ]
        return values.allSatisfy { abs(self[keyPath: $0] - other[keyPath: $0]) <= tolerance }
    }
}

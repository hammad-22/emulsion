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
                return Entry(name: name, report: report?.stock, problems: problems(stock, report: report))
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
        let shippedChoices = numbers(FittingReport.NotFitted(stock))
        let reportedChoices = numbers(report.notFitted)
        if shippedChoices.count != reportedChoices.count
            || !zip(shippedChoices, reportedChoices).allSatisfy({ abs($0 - $1) <= tolerance })
        {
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

    /// A missing green share counts as −1, so adding or dropping one is a change.
    private static func numbers(_ choices: FittingReport.NotFitted) -> [Double] {
        let (print, rendering) = (choices.print, choices.rendering)
        let vectors = [print.gamma, print.dyes[0], print.dyes[1], print.dyes[2]]
        return choices.sensitivity.flatMap { $0 } + vectors.flatMap { [$0.x, $0.y, $0.z] }
            + [
                print.minimumDensity, print.densityRange, print.shape, rendering.highlightChromaRetention, rendering.middleGrayOut,
                rendering.halationGreenShare ?? -1,
            ]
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

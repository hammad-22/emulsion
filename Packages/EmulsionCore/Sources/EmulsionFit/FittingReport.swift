import EmulsionCore
import Foundation
import simd

/// The publishable report on one fitted stock (MOV-110), committed beside its stock file: parameters, residual statistics,
/// gray-scale checks and source documents. It never holds a traced sample; `NegativeFitReport` does and stays local.
struct FittingReport: Codable, Sendable, Equatable {
    static let supportedFormatVersion = 1
    static let committedFileName = "fitting-report.json"
    static let committedSummaryFileName = "fitting-report.md"

    let formatVersion: Int
    let tool: String
    let stock: String
    let fitDate: String?
    let source: StockManifest.Source
    let conditions: String
    let characteristicSHA256: String
    let spectralDyeDensitySHA256: String
    let standards: [StandardsManifest.Entry]
    let digitizingUncertainty: StockManifest.Uncertainty
    let midGrayLogExposure: Double
    let lastTracedStops: Double
    let layers: [Layer]
    let printingDensity: PrintingDensityConversion
    let grayScale: GrayScale
    let notFitted: NotFitted

    /// The rest of what decides the stock's colors: set by hand, except the print gammas, which follow from the fit. Recorded
    /// so the gate notices a change the gray scale can't show.
    struct NotFitted: Codable, Sendable, Equatable {
        /// Rows: red-, green-, blue-sensitive layer.
        let sensitivity: [[Double]]
        var print: FilmStock.Print
        let rendering: FilmStock.Rendering

        init(_ stock: FilmStock) {
            let rows = stock.negative.sensitivity.transpose
            sensitivity = (0..<3).map { [rows[$0].x, rows[$0].y, rows[$0].z] }
            print = stock.print
            rendering = stock.rendering
        }
    }

    /// One layer of the engine's toe-and-shoulder curve.
    struct Layer: Codable, Sendable, Equatable {
        let layer: NegativeFit.Layer
        let parameters: [NegativeFitReport.Parameter]
        let converged: Bool
        let parametersOnBounds: [String]
        /// Measured − fitted.
        let dyeAmount: NegativeFitReport.Statistics
        let statusM: NegativeFitReport.Statistics
        let interpolatedSampleCount: Int
        let shoulderBeyondLastTracedStops: Double?

        func value(_ name: String) -> Double? { parameters.first { $0.name == name }?.value }
    }

    /// - Parameter fitted: the stock file written from `report`; its gray scale is measured through the engine.
    init(_ report: NegativeFitReport, fitted: FilmStock) throws {
        guard let fit = report.fit(.toeShoulder) else {
            throw NegativeFitError.fittedStockRejected("the report has no toe-and-shoulder fit.")
        }
        formatVersion = Self.supportedFormatVersion
        tool = report.tool
        stock = report.stock
        fitDate = fitted.provenance.fitDate
        source = report.source
        conditions = report.densitometry
        characteristicSHA256 = report.characteristicSHA256
        spectralDyeDensitySHA256 = report.spectralDyeDensitySHA256
        standards = report.standards
        digitizingUncertainty = report.digitizingUncertainty
        midGrayLogExposure = report.midGrayLogExposure
        lastTracedStops = report.lastTracedStops
        layers = fit.layers.map {
            Layer(
                layer: $0.layer, parameters: $0.parameters, converged: $0.optimizer.converged,
                parametersOnBounds: $0.optimizer.parametersOnBounds, dyeAmount: $0.dyeAmount, statusM: $0.statusM,
                interpolatedSampleCount: $0.interpolatedSampleCount, shoulderBeyondLastTracedStops: $0.shoulderBeyondLastTracedStops)
        }
        printingDensity = report.printingDensity
        grayScale = try GrayScale(FilmModel(stock: fitted))
        notFitted = NotFitted(fitted)
    }

    /// The report committed for `stock` under `directory`; nil when there is none.
    static func committed(_ stock: String, in directory: URL) throws(FitError) -> FittingReport? {
        let file = directory.appending(path: "\(stock)/\(committedFileName)")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let report: FittingReport
        do {
            report = try JSONDecoder().decode(FittingReport.self, from: DigitizedStock.read(file))
        } catch let error as FitError {
            throw error
        } catch {
            throw .invalidManifest(file: file.path, reason: String(describing: error))
        }
        guard report.formatVersion == supportedFormatVersion else {
            throw .invalidManifest(file: file.path, reason: "unsupported formatVersion \(report.formatVersion).")
        }
        guard report.stock == stock else {
            throw .invalidManifest(file: file.path, reason: "it reports on \(report.stock), not \(stock).")
        }
        return report
    }
}

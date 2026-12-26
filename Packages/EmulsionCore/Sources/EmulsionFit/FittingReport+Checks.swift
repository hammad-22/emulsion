import Foundation

extension FittingReport {
    /// Fit error allowed per layer, Status M density: MOV-25's acceptance, which docs/BACKLOG.md (S4) sets for every stock.
    static let maximumStatusMRMS = NegativeFitReport.targetRMS
    /// Error allowed when dye amounts become printing density, D: largest on the gray scale, RMS over the color lattice. The
    /// same figure as the curve fit's; chosen for this gate, not sourced.
    static let maximumPrintingDensityError = 0.03
    /// The engine's own calibration tolerance (docs/ENGINE.md, "Stock files").
    static let maximumMidGrayError = 1e-6
    /// Display-linear R, G, B spread allowed along the gray scale: the limit `FilmStockTests` holds the default stock to.
    static let maximumGraySpread = 0.004

    struct Check: Sendable, Equatable {
        let name: String
        let result: String
        let requirement: String
        let passed: Bool
    }

    /// Computed from the report's own numbers, never stored: an edited verdict can't pass a stock.
    var checks: [Check] {
        let bounded = layers.flatMap { layer in layer.parametersOnBounds.map { "\(layer.layer.rawValue) \($0)" } }
        let unsettled = layers.filter { !$0.converged }.map(\.layer.rawValue)
        let rises = [grayScale.smallestDyeAmountRise, grayScale.smallestPrintingDensityRise, grayScale.smallestPrintRise]
        let grays = printingDensity.neutralScale.maxAbs
        let colors = printingDensity.lattice.rms
        return [
            Check(
                name: "Every layer fitted to traced samples", result: layers.map { "\($0.statusM.sampleCount)" }.joined(separator: " / "),
                requirement: "red, green and blue, more samples than parameters",
                passed: layers.map(\.layer) == NegativeFit.Layer.allCases
                    && layers.allSatisfy { $0.statusM.sampleCount > $0.parameters.count && !$0.parameters.isEmpty }),
            Check(
                name: "Fit settled", result: unsettled.isEmpty ? "all layers" : "not \(unsettled.joined(separator: ", "))",
                requirement: "all layers", passed: unsettled.isEmpty),
            Check(
                name: "Parameters on a search limit", result: bounded.isEmpty ? "none" : bounded.joined(separator: ", "),
                requirement: "none", passed: bounded.isEmpty),
            Check(
                name: "Fit error, Status M RMS (D)",
                result: layers.map { String(format: "%.4f", $0.statusM.rms) }.joined(separator: " / "),
                requirement: String(format: "at most %.2f per layer", Self.maximumStatusMRMS),
                passed: layers.allSatisfy { $0.statusM.rms <= Self.maximumStatusMRMS }),
            Check(
                name: "Printing-density error (D), grays largest; colors RMS",
                result: [grays, colors].map { $0.map { String(format: "%.4f", $0) }.joined(separator: " / ") }.joined(separator: "; "),
                requirement: String(format: "at most %.2f per channel", Self.maximumPrintingDensityError),
                passed: [grays, colors].allSatisfy { $0.count == 3 && $0.allSatisfy { $0 <= Self.maximumPrintingDensityError } }),
            Check(
                name: "Mid-gray prints neutral at its target", result: String(format: "off by %.0e", grayScale.midGrayError),
                requirement: String(format: "within %.0e", Self.maximumMidGrayError),
                passed: grayScale.midGrayError <= Self.maximumMidGrayError),
            Check(
                name: "Grays stay gray, largest R/G/B spread",
                result: String(format: "%.4f at %+.1f stops", grayScale.largestSpread, grayScale.largestSpreadStops),
                requirement: String(
                    format: "under %.3f, %+.0f to %+.0f stops", Self.maximumGraySpread, GrayScale.neutralStops.lowerBound,
                    GrayScale.neutralStops.upperBound),
                passed: grayScale.largestSpread < Self.maximumGraySpread),
            Check(
                name: "More light: more dye, more printing density, brighter print",
                result: "smallest rises " + rises.map { String(format: "%.1e", $0) }.joined(separator: " / "),
                requirement: String(
                    format: "all above 0 every %.1f stop, %+.0f to %+.0f stops", GrayScale.risingStep, GrayScale.risingStops.lowerBound,
                    GrayScale.risingStops.upperBound),
                passed: rises.allSatisfy { $0 > 0 }),
        ]
    }

    var passes: Bool { checks.allSatisfy(\.passed) }
}

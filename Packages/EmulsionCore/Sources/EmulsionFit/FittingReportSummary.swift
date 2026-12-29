import Foundation

/// The Markdown page committed beside a stock's `FittingReport`.
enum FittingReportSummary {
    static func text(_ report: FittingReport) -> String {
        let source = report.source
        var lines = [
            "# Fitting report: \(report.stock)",
            "",
            "**\(report.passes ? "Passes" : "FAILS")** the fit checks below. A pass means the curves follow the published datasheet and "
                + "the stock prints clean grays. It is not a comparison with real film. `emulsion-fit library` also checks that the shipped stock and the fit's inputs still match.",
            "",
            "Written by \(report.tool)\(report.fitDate.map { ", fit dated \($0)" } ?? ""). Do not edit by hand.",
            "",
            "## Checks",
            "",
            "| Check | Result | Required | |",
            "| --- | --- | --- | --- |",
        ]
        lines += report.checks.map { "| \($0.name) | \($0.result) | \($0.requirement) | \($0.passed ? "pass" : "**FAIL**") |" }
        lines += [
            "",
            "Three numbers are red / green / blue, except the last check: dye amount / printing density / print.",
            "",
            "## Fitted curves",
            "",
            "Dye amount against log10 exposure from mid-gray. ± is the fit's standard error; it leaves out the error of reading the chart.",
            "",
            "| Layer | " + (report.layers.first?.parameters.map(\.name).joined(separator: " | ") ?? "") + " |",
            "| --- |" + String(repeating: " ---: |", count: report.layers.first?.parameters.count ?? 0),
        ]
        lines += report.layers.map { layer in
            "| \(layer.layer.rawValue) | " + layer.parameters.map(estimate).joined(separator: " | ") + " |"
        }
        lines += [
            "",
            "The offset is not stored in the stock: the printer lights absorb it. The last traced sample is "
                + String(format: "%+.2f", report.lastTracedStops) + " stops from mid-gray; the curve beyond it is extrapolated.",
            "",
            "## Residuals (measured − fitted)",
            "",
            "| Layer | Quantity | Samples | RMS | Largest | Toe mean | Middle mean | Shoulder mean |",
            "| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |",
        ]
        lines += report.layers.flatMap { layer in
            [("dye amount", layer.dyeAmount), ("Status M (D)", layer.statusM)].map { name, statistics in
                "| \(layer.layer.rawValue) | \(name) | \(statistics.sampleCount) | "
                    + ([statistics.rms, statistics.maxAbsResidual].map { String(format: "%.4f", $0) }
                    + statistics.thirds.map { String(format: "%+.4f", $0.meanResidual) }).joined(separator: " | ")
                    + " |"
            }
        }
        lines += [
            "",
            "Samples read from a bridged or shared line: "
                + report.layers.map { "\($0.layer.rawValue) \($0.interpolatedSampleCount)" }.joined(separator: ", ")
                + String(
                    format: ". Reading error per point (1σ): %.3f log10 exposure, %.3f D.", report.digitizingUncertainty.x,
                    report.digitizingUncertainty.y),
            "",
            "## Printing density",
            "",
            "\(report.printingDensity.formula): dye amounts to the density the print stock sees.",
            "",
            "| Channel | cyan | magenta | yellow | Grays, largest residual (D) | Colors, RMS (D) | Colors, largest (D) |",
            "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
        ]
        let conversion = report.printingDensity
        lines += zip(NegativeFit.Layer.allCases, conversion.matrix).enumerated().map { index, row in
            "| \(row.0.rawValue) | "
                + (row.1 + [conversion.neutralScale.maxAbs[index], conversion.lattice.rms[index], conversion.lattice.maxAbs[index]]).map {
                    String(format: "%.4f", $0)
                }
                .joined(separator: " | ") + " |"
        }
        lines += [
            "",
            "## Sources",
            "",
            "- Datasheet: \(source.publisher) \(source.document), \"\(source.title)\", \(source.revision). <\(source.url)>",
            "- PDF SHA-256: `\(source.pdfSHA256)`",
            "- Chart conditions: \(report.conditions)",
            "- Mid-gray: log10 exposure \(report.midGrayLogExposure) lux-seconds on the chart (approximate)",
            "- Traced curves, kept local (SHA-256): characteristic `\(report.characteristicSHA256)`, dye density "
                + "`\(report.spectralDyeDensitySHA256)`",
        ]
        lines += report.standards.map { "- \($0.standard) (\($0.edition)), \($0.table)" }
        lines += [
            "",
            "Not fitted, so not judged here: layer sensitivities, the print's dyes and curve shape, the overall contrast and the "
                + "rendering choices. The JSON report records them, so changing one calls for a new report. The light the film is "
                + "balanced for is set in the shipped stock and is not recorded.",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    private static func estimate(_ parameter: NegativeFitReport.Parameter) -> String {
        String(format: "%.4f", parameter.value) + (parameter.standardError.map { String(format: " ± %.4f", $0) } ?? "")
    }
}

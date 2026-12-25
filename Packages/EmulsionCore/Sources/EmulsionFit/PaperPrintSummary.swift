import Foundation

/// The Markdown summary `emulsion-fit paper` writes; the JSON report has the numbers in full.
enum PaperPrintSummary {
    static func text(_ report: PaperPrintReport) -> String {
        var lines = [
            "# \(report.paper): reflection print",
            "",
            "Source: \(report.source.document), \(report.source.revision). Computed by \(report.tool).",
            "",
        ]
        lines += report.notes.map { "- \($0)" }
        lines += [
            "",
            "Gelatin n = \(report.refractiveIndex), surface reflectance \(report.surfaceReflectance).",
            "Dye chart read as \(report.dyeCurves.rawValue) (chosen by: \(report.dyeCurvesChosenBy.rawValue)).",
            "",
            "## Do the dyes rebuild the sheet's neutral?",
            "",
        ]
        if report.dyeCurvesChosenBy == .inconclusiveNeutralCheck {
            lines += ["**Inconclusive:** the readings are too close, or none fits. Decide with --dye-curves first.", ""]
        }
        if report.neutralChecks.isEmpty {
            lines.append("The sheet draws no usable neutral, so the reading of its dye chart is unchecked.")
        } else {
            lines += ["| Dye chart read as | C | M | Y | RMS (D) | max (D) | at nm |", "| --- | ---: | ---: | ---: | ---: | ---: | ---: |"]
            lines += report.neutralChecks.map { check in
                "| \(check.dyeCurves.rawValue) | \(row(check.amounts + [check.rms, check.maxAbsResidual])) | "
                    + "\(String(format: "%.0f", check.wavelengthOfMax)) |"
            }
        }
        lines += [
            "",
            "## Status A, red / green / blue (D)",
            "",
            "| | R | G | B |",
            "| --- | ---: | ---: | ---: |",
            "| Minimum density, chart | \(row(report.chartMinimumDensity)) |",
            "| Minimum density, model | \(row(report.modelMinimumDensity)) |",
            "| Fitted curves, RMS residual | \(row(report.curveResiduals.rms)) |",
            "| Fitted curves, max residual | \(row(report.curveResiduals.maxAbs)) |",
            "| Per-channel engine form, neutral max | \(row(report.engineForm.neutralScale.maxAbs)) |",
            "| Per-channel engine form, colors RMS | \(row(report.engineForm.lattice.rms)) |",
            "| Per-channel engine form, colors max | \(row(report.engineForm.lattice.maxAbs)) |",
            "",
            "## Single-pass dye curves",
            "",
            "| Dye | gamma | range | center | shape | RMS | max | at bound | stopped by |",
            "| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |",
        ]
        lines += report.curves.map { curve in
            "| \(curve.dye.rawValue) | \(row([curve.gamma, curve.range, curve.center, curve.shape, curve.rms, curve.maxAbs])) | "
                + "\(curve.anyParameterAtBound ? "yes" : "no") | \(curve.termination.rawValue) |"
        }
        lines += ["", "## Printing \(report.negative.stock) on this paper", ""]
        if let engine = report.negative.conversions.engine {
            lines += [
                "Paper printing density per unit dye (rows R, G, B); largest change from cinema printing density "
                    + "\(row([report.negative.matrixChangeFromAcademy])).",
                "",
                "| | C | M | Y | neutral max (D) |",
                "| --- | ---: | ---: | ---: | ---: |",
            ]
            lines += zip(zip(["R", "G", "B"], engine.matrix), engine.neutralScale.maxAbs).map { channel, residual in
                "| \(channel.0) | \(row(channel.1 + [residual])) |"
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func row(_ values: [Double]) -> String { values.map { String(format: "%.4f", $0) }.joined(separator: " | ") }
}

import Foundation

/// The Markdown summary `emulsion-fit slide` writes; the JSON report has the numbers in full.
enum SlideFilmSummary {
    static func text(_ report: SlideFilmReport) -> String {
        var lines = [
            "# \(report.film): slide film",
            "",
            "Source: \(report.source.document), \(report.source.revision). Computed by \(report.tool).",
            "",
        ]
        lines += report.notes.map { "- \($0)" }
        lines += ["", "## Do the dyes rebuild the sheet's neutral?", ""]
        if let check = report.neutralCheck {
            lines += [
                "\(check.meetsTarget ? "Yes" : "**No**"): largest miss \(row([check.maxAbsResidual])) D at "
                    + "\(String(format: "%.0f", check.wavelengthOfMax)) nm (target \(DyeSumCheck.targetMaxResidual)), "
                    + "RMS \(row([check.rms])) D.",
                "",
                "| | C | M | Y |",
                "| --- | ---: | ---: | ---: |",
                "| Amounts of the drawn dyes | \(row(check.amounts)) |",
            ]
        } else {
            lines.append("The sheet draws no neutral, so its dye curves are unchecked.")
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
            "",
            "## Dye curves",
            "",
            "Mid-gray at log10 exposure \(report.midGrayLogExposure).",
            "",
            "| Dye | offset | gamma | highlight | width | shadow | width | max amount | RMS | max | at bound | stopped by |",
            "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |",
        ]
        lines += report.curves.map { curve in
            let numbers = [
                curve.offset, curve.gamma, curve.highlightExposure, curve.highlightWidth, curve.shadowExposure, curve.shadowWidth,
                curve.maximumAmount, curve.rms, curve.maxAbs,
            ]
            return "| \(curve.dye.rawValue) | \(row(numbers)) | \(curve.anyParameterAtBound ? "yes" : "no") | "
                + "\(curve.termination.rawValue) |"
        }
        lines += [
            "",
            "## Viewing through \(report.bins.wavelengths.count) wavelengths instead of 5 nm",
            "",
            "| Light | kelvin | RMS Delta E76 | max Delta E76 |",
            "| --- | ---: | ---: | ---: |",
        ]
        lines += report.viewing.map { viewing in
            "| \(viewing.light.rawValue) | \(String(format: "%.0f", viewing.kelvin)) | \(row([viewing.rmsDeltaE76, viewing.maxDeltaE76])) |"
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func row(_ values: [Double]) -> String { values.map { String(format: "%.4f", $0) }.joined(separator: " | ") }
}

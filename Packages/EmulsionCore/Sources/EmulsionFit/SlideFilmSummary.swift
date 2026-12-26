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
        lines += ourDyes(report)
        return lines.joined(separator: "\n") + "\n"
    }

    private static func ourDyes(_ report: SlideFilmReport) -> [String] {
        let parameters = report.parameters
        let meetsTarget = parameters.colorShift.maxDeltaE76 <= SlideFilmParameters.targetMaxDeltaE76
        var lines = [
            "",
            "## Our own dye curves instead of the sheet's",
            "",
            "Chosen: at most \(parameters.colorShift.bandCount) bands per dye. Target, largest Delta E76 "
                + "\(SlideFilmParameters.targetMaxDeltaE76) at 5 nm: \(meetsTarget ? "met" : "**missed**").",
            "",
            "| Bands | light | RMS Delta E76 | max | RMS, 16 wavelengths | max, 16 wavelengths |",
            "| ---: | --- | ---: | ---: | ---: | ---: |",
        ]
        for trial in report.bandTrials {
            lines += trial.differences.map {
                "| \(trial.bandCount) | \($0.light.rawValue) | "
                    + "\(row([$0.rmsDeltaE76, $0.maxDeltaE76, $0.binnedRMSDeltaE76, $0.binnedMaxDeltaE76])) |"
            }
        }
        lines += report.failedBandCounts.map { "| \($0) | couldn't rebuild the film | | | | |" }
        lines += [
            "",
            "| Dye | bands | RMS, of peak | max, of peak | stopped by |",
            "| --- | ---: | ---: | ---: | --- |",
        ]
        lines += parameters.dyes.map {
            "| \($0.dye.rawValue) | \($0.bands.count) | \(row([$0.rms, $0.maxAbs])) | \($0.termination.rawValue) |"
        }
        lines += [
            "",
            "| Status A with our dyes (D) | R | G | B |",
            "| --- | ---: | ---: | ---: |",
            "| Fitted curves, RMS residual | \(row(parameters.curveResiduals.rms)) |",
            "| Fitted curves, max residual | \(row(parameters.curveResiduals.maxAbs)) |",
        ]
        return lines
    }

    private static func row(_ values: [Double]) -> String { values.map { String(format: "%.4f", $0) }.joined(separator: " | ") }
}

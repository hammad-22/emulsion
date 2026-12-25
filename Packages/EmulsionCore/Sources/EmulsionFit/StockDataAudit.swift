/// Checks on digitized data beyond loading; each finding is a readable sentence.
enum StockDataAudit {
    /// Grid steps: parsing `-3.70` gives `-74.000000001 × 0.05`.
    static let gridTolerance = 1e-6
    /// A tracing can't resolve less than a chart pixel (0.006 D on 250D, 0.016 D on 2383).
    static let tracingTolerancePixels = 1.0
    /// How far a paper's density may really fall past its maximum, D: E-4070 draws red falling 0.020.
    static let paperShoulderFall = 0.03
    /// The manifest rounds `xRange` to three decimals.
    static let rangeRounding = 0.0005

    static func findings(for stock: DigitizedStock) -> [String] {
        stock.charts.flatMap { offGrid($0) + outsideTracedRange($0) } + reversals(stock.characteristic, filmType: stock.manifest.filmType)
    }

    static func offGrid(_ chart: DigitizedChart) -> [String] {
        let step = chart.entry.gridStep
        let xs = Set(chart.curves.flatMap(\.x)).sorted()
        return xs.filter { abs($0 / step - ($0 / step).rounded()) > gridTolerance }
            .map { "\(chart.file): x = \($0) is off the \(step) grid." }
    }

    /// The digitizer resamples up to half a pixel beyond the traced ends.
    static func outsideTracedRange(_ chart: DigitizedChart) -> [String] {
        let slack = 0.5 / chart.entry.xAxis.pixelsPerUnit + rangeRounding
        return chart.curves.compactMap { curve in
            guard let range = chart.entry.curves[curve.name]?.xRange, range.count == 2 else {
                return "\(chart.file): \(curve.name) has no xRange in the manifest."
            }
            let outside = curve.x.filter { $0 < range[0] - slack || $0 > range[1] + slack }
            return outside.isEmpty ? nil : "\(chart.file): \(curve.name) has samples at \(outside) outside its xRange \(range)."
        }
    }

    /// Slides lose density with exposure; everything else gains it, though a paper may fall slightly past its maximum.
    static func reversals(_ chart: DigitizedChart, filmType: StockManifest.FilmType) -> [String] {
        let pixel = tracingTolerancePixels / chart.entry.yAxis.pixelsPerUnit
        let drawnFall = filmType == .reflectionPaper ? paperShoulderFall : 0
        let falls = filmType == .slideFilm
        return chart.curves.flatMap { curve in
            let maximum = curve.y.max() ?? 0
            var extreme = falls ? Double.infinity : -Double.infinity
            var findings: [String] = []
            for (x, y) in zip(curve.x, curve.y) {
                let tolerance = extreme == maximum ? max(pixel, drawnFall) : pixel
                if falls ? y > extreme + tolerance : y < extreme - tolerance {
                    findings.append(
                        "\(chart.file): \(curve.name) \(falls ? "rises" : "falls") to \(y) at \(x), "
                            + "\(falls ? "above" : "below") its earlier \(extreme).")
                }
                extreme = falls ? min(extreme, y) : max(extreme, y)
            }
            return findings
        }
    }
}

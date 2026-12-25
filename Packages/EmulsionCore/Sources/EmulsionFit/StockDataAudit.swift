/// Checks on digitized data beyond loading; each finding is a readable sentence.
enum StockDataAudit {
    /// Grid steps: parsing `-3.70` gives `-74.000000001 × 0.05`.
    static let gridTolerance = 1e-6
    /// A tracing can't resolve less than a chart pixel (0.006 D on 250D, 0.016 D on 2383).
    static let tracingTolerancePixels = 1.0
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

    /// Slides lose density with exposure; everything else gains it.
    static func reversals(_ chart: DigitizedChart, filmType: StockManifest.FilmType) -> [String] {
        let tolerance = tracingTolerancePixels / chart.entry.yAxis.pixelsPerUnit
        let falls = filmType == .slideFilm
        return chart.curves.flatMap { curve in
            var extreme = falls ? Double.infinity : -Double.infinity
            var findings: [String] = []
            for (x, y) in zip(curve.x, curve.y) {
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

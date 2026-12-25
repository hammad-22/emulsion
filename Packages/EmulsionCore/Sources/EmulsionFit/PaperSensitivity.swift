import Foundation

/// How a paper sees the negative: its layer sensitivities times the enlarger's light (docs/CONSTANTS.md).
enum PaperSensitivity {
    /// The layer each printing-density channel exposes: red, green, blue.
    static let layers = ["cyan_forming_layer", "magenta_forming_layer", "yellow_forming_layer"]
    /// Assumed: an unfiltered tungsten lamp.
    static let enlargerKelvin = PlanckianIlluminant.tungstenCCT

    /// Peak-normalized; zero where the sheet draws no sensitivity.
    static func responsivities(chart: DigitizedChart, stock: String, grid: [Double] = SpectralResponsivities.grid)
        throws(PaperPrintError) -> SpectralResponsivities
    {
        var channels: [[Double]] = []
        for layer in layers {
            guard let curve = chart.curve(named: layer), let first = curve.x.first, let last = curve.x.last else {
                throw .missingCurve(stock: stock, curve: layer)
            }
            let products = grid.map { nanometers in
                (first...last).contains(nanometers)
                    ? pow(10, curve.value(at: nanometers, edge: .hold))
                        * PlanckianIlluminant.relativePower(nanometers: nanometers, kelvin: enlargerKelvin)
                    : 0
            }
            guard let peak = products.max(), peak > 0 else { throw .emptySensitivity(stock: stock, curve: layer) }
            channels.append(products.map { $0 / peak })
        }
        return SpectralResponsivities(name: "Paper printing density", wavelengths: grid, channels: channels)
    }
}

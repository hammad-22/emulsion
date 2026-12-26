/// The negative a photo is printed with. Both are fitted to published camera-negative datasheets and print on the same
/// print stock unless the edit picks paper (`PrintMaterial`); names describe the film, never a product (MOV-92).
public enum FilmStockChoice: String, Codable, CaseIterable, Sendable {
    /// Daylight-balanced (`Resources/Stocks/emulsion-default.json`): RAW develops at the photo's own white balance.
    case standard
    /// Tungsten-balanced 500-speed negative (`Resources/Stocks/tungsten-500.json`), balanced for 3200 K light.
    case tungsten

    /// The film system for this choice on its own print film.
    var model: FilmModel { model(on: .film) }

    /// The film system for this choice printed on `material`, loaded and calibrated once per process.
    func model(on material: PrintMaterial) -> FilmModel {
        switch (self, material) {
        case (.standard, .film): FilmLook.stock
        case (.tungsten, .film): FilmLook.tungstenStock
        case (.standard, .paper): FilmLook.stockOnPaper
        case (.tungsten, .paper): FilmLook.tungstenStockOnPaper
        }
    }

    /// The lamp energy (`Adjustments.highlightEnergyStops`) of this stock without its backing; artistic, the owner's pick
    /// for the night looks (docs/DECISIONS.md, 16 Nov 2026).
    var unbackedLampEnergyStops: Double {
        switch self {
        case .standard: 8.8
        case .tungsten: 9.25
        }
    }
}

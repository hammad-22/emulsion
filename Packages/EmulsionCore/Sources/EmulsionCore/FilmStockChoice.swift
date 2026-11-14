/// The negative a photo is printed with. Both are fitted to published camera-negative datasheets and print on the same
/// print stock; names describe the film, never a product (MOV-92).
public enum FilmStockChoice: String, Codable, CaseIterable, Sendable {
    /// Daylight-balanced (`Resources/Stocks/emulsion-default.json`): RAW develops at the photo's own white balance.
    case standard
    /// Tungsten-balanced 500-speed negative (`Resources/Stocks/tungsten-500.json`), balanced for 3200 K light.
    case tungsten

    /// The film system for this choice, loaded and calibrated once per process.
    public var model: FilmModel {
        switch self {
        case .standard: FilmLook.stock
        case .tungsten: FilmLook.tungstenStock
        }
    }
}

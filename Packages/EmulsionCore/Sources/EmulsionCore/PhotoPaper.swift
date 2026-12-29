import Foundation

/// A photo paper any negative can be printed on, with where its values came from (`Resources/Papers/*.json`).
struct PhotoPaper: Codable, Sendable, Equatable {
    static let supportedFormatVersion = 1
    /// Every paper the engine ships.
    static let bundledNames: Set = ["glossy-paper"]

    let formatVersion: Int
    let name: String
    let provenance: FilmStock.Provenance
    /// The fitted paper.
    let reflection: FilmStock.Reflection
    /// Scales each layer's gamma so grays print neutral: a paper's layer contrasts are matched to the negatives it prints,
    /// and this one was made for others than the engine's.
    let layerContrast: SIMD3<Double>

    /// A paper shipped with the engine, `Resources/Papers/<name>.json`.
    static func bundled(named name: String) throws(EmulsionError) -> PhotoPaper {
        let data = try FilmStock.bundledFile(named: name)
        guard let paper = try? JSONDecoder().decode(PhotoPaper.self, from: data), paper.formatVersion == supportedFormatVersion else {
            throw .invalidStock("The bundled paper \(name) is malformed or not format version \(supportedFormatVersion).")
        }
        return paper
    }
}

extension FilmStock {
    /// This stock's negative printed on `paper` instead of its print film, whose viewing (a projection's) goes with it.
    func printed(on paper: PhotoPaper) -> FilmStock {
        var stock = self
        stock.print.reflection = paper.reflection
        stock.print.reflection?.gamma *= paper.layerContrast
        stock.viewing = nil
        return stock
    }
}

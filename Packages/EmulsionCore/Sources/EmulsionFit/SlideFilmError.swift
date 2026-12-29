import Foundation

/// Why a slide film's datasheet couldn't be turned into dye curves.
enum SlideFilmError: LocalizedError, Equatable {
    case notASlideFilm(String)
    case missingMidGray(String)
    case noStraightLine(stock: String, dye: String)

    var errorDescription: String? {
        switch self {
        case .notASlideFilm(let id):
            return "\(id) is not a slide film (manifest filmType); emulsion-fit slide doesn't apply."
        case .missingMidGray(let id):
            return "\(id): the characteristic chart has no camera stops to place mid-gray; pass --mid-gray-log-exposure."
        case .noStraightLine(let stock, let dye):
            return "\(stock): too few falling \(dye) samples in the middle of the curve to start its fit."
        }
    }
}

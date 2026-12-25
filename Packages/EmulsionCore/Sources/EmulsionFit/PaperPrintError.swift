import Foundation

/// Why a paper's datasheet couldn't be turned into single-pass dye curves.
enum PaperPrintError: LocalizedError, Equatable {
    case notAReflectionPaper(String)
    case missingCurve(stock: String, curve: String)
    case densityOutOfReach(Double, surfaceReflectance: Double)
    case impossibleBase(minimumDensity: Double, baseReflectance: Double)
    case noStraightLine(stock: String, dye: String)
    case singularConversion(String)
    case emptySensitivity(stock: String, curve: String)

    var errorDescription: String? {
        switch self {
        case .notAReflectionPaper(let id):
            return "\(id) is not a reflection paper (manifest filmType); emulsion-fit paper doesn't apply."
        case .missingCurve(let stock, let curve):
            return "\(stock): no \(curve) curve."
        case .densityOutOfReach(let density, let surfaceReflectance):
            return "Reflection density \(density) can't be reached: a surface reflectance of \(surfaceReflectance) alone limits it to "
                + "\(-log10(surfaceReflectance)). Pass a lower --surface-reflectance."
        case .impossibleBase(let minimumDensity, let baseReflectance):
            return "Minimum density \(minimumDensity) needs a paper base reflectance of \(baseReflectance), outside 0 to 1."
        case .noStraightLine(let stock, let dye):
            return "\(stock): too few \(dye) samples in the middle of the curve to start its fit."
        case .singularConversion(let stock):
            return "\(stock): the per-channel fit is singular: its dye amounts don't span three independent directions."
        case .emptySensitivity(let stock, let curve):
            return "\(stock): \(curve) has no sensitivity inside the wavelength grid."
        }
    }
}

import Foundation

public enum EmulsionError: LocalizedError, Equatable {
    case unsupportedPhoto, unsupportedVideoFormat, renderFailed, kernelsMissing
    /// A camera RAW file, other than a DNG, that Apple's decoder can't read (MOV-223).
    case unreadableCameraRAW
    /// A stock the engine can't print with; the reason (developer English) is `failureReason`.
    case invalidStock(String)
    /// A film scan file that can't be read; the reason (developer English) is `failureReason`.
    case unreadableScan(String)
    case libraryUnreadable, librarySaveFailed, libraryDeleteFailed
    case invalidRecipe, recipeVersionUnsupported, recipeModelUnsupported, recipesUnreadable, recipeSaveFailed
    case unreadableHighlightEnergyMap
    /// The edit has no simulated negative to export: a non-film process, slide film, or a finished picture printed relative to itself.
    case noNegativeToExport
    /// A map stored in a format this version no longer renders (MOV-158: version 1 held stops over Apple's rebuilt
    /// clipped light); measure the photo again.
    case outdatedHighlightEnergyMap
    public var errorDescription: String? {
        switch self {
        case .outdatedHighlightEnergyMap:
            return String(localized: "This photo's highlight measurement is from an older version and is measured again.", bundle: .module)
        case .unreadableHighlightEnergyMap:
            return String(localized: "This photo's highlight measurement couldn't be read.", bundle: .module)
        case .noNegativeToExport:
            return String(localized: "Only RAW and log photos with a film look have a negative to export.", bundle: .module)
        case .invalidRecipe: return String(localized: "This look file is invalid or contains unsupported adjustments.", bundle: .module)
        case .recipeVersionUnsupported:
            return String(localized: "This look uses an unsupported file version. Try updating Emulsion.", bundle: .module)
        case .recipeModelUnsupported:
            return String(localized: "This look needs a different film model and can't be applied here.", bundle: .module)
        case .recipesUnreadable:
            return String(
                localized: "Your saved looks couldn't be read. The file was kept; saving looks is disabled until it can be read.",
                bundle: .module)
        case .recipeSaveFailed: return String(localized: "This look couldn't be saved. Your saved looks were kept.", bundle: .module)
        case .unsupportedPhoto: return String(localized: "This photo format isn't supported.", bundle: .module)
        case .unreadableCameraRAW:
            return String(
                localized: "This camera RAW file can't be opened at full quality. Converting it to DNG may help.", bundle: .module)
        case .unsupportedVideoFormat: return String(localized: "This video format isn't supported.", bundle: .module)
        case .renderFailed: return String(localized: "The photo couldn't be rendered.", bundle: .module)
        case .kernelsMissing: return String(localized: "Emulsion's image kernels are missing from the app bundle.", bundle: .module)
        case .invalidStock: return String(localized: "This film stock can't be used.", bundle: .module)
        case .unreadableScan: return String(localized: "This film scan can't be read.", bundle: .module)
        case .libraryUnreadable:
            return String(
                localized:
                    "Emulsion couldn't read part of its library. Your original files were kept, but some recovered photos may use the default look.",
                bundle: .module)
        case .librarySaveFailed:
            return String(localized: "Your changes couldn't be saved. Check that there's free storage space.", bundle: .module)
        case .libraryDeleteFailed:
            return String(localized: "The photo was removed from the library, but its original file couldn't be deleted.", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case .invalidStock(let reason), .unreadableScan(let reason): return reason
        default: return nil
        }
    }

    /// Description and failure reason together, for logs and developer tools.
    package var developerDescription: String {
        [errorDescription, failureReason].compactMap { $0 }.joined(separator: " ")
    }
}

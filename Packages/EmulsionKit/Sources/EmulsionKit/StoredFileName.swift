import Foundation

/// The names Emulsion stores its files under. They are on users' disks: never rename one.
enum StoredFileName {
    static let appFolder = "Emulsion"
    static let libraryIndex = "library.json"
    static let unreadableLibraryIndexPrefix = "library-unreadable-"
    static let importStagingPrefix = ".import-"
    static let lockedCaptureStaging = "\(importStagingPrefix)locked"
    /// Lock Screen photos already imported, by session, until the system deletes the session (MOV-122).
    static let importedLockedCaptures = "imported-locked-captures.json"
    static let recipes = "recipes.json"
    static let thumbnailsFolder = "Thumbnails"
    static let thumbnailExtension = "jpg"
    /// `<original file name>.highlights`: a photo's highlight energy map (MOV-158). Never a UUID name, so recovery
    /// never mistakes it for an original.
    static let highlightMapExtension = "highlights"

    static func highlightMap(forOriginal fileName: String) -> String { "\(fileName).\(highlightMapExtension)" }

    static var appFolderURL: URL { URL.applicationSupportDirectory.appending(path: appFolder, directoryHint: .isDirectory) }
    /// In Caches: the system may delete it when space is short, and the app renders again.
    static var thumbnailsFolderURL: URL {
        URL.cachesDirectory.appending(path: appFolder, directoryHint: .isDirectory).appending(
            path: thumbnailsFolder, directoryHint: .isDirectory)
    }
}

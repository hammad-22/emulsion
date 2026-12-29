import Foundation
import Photos

extension Error {
    /// Only the Settings app can undo this: iOS asks once.
    public var isPhotosAccessDenied: Bool { self as? PhotoLibrarySaver.Failure == .denied }
}

/// Add-only access: Emulsion never reads the user's library.
enum PhotoLibrarySaver {
    enum Failure: LocalizedError {
        case denied
        var errorDescription: String? {
            String(localized: "Allow Emulsion to add photos in Settings to save exports.", bundle: .module)
        }
    }

    /// Asks the first time; later calls answer at once.
    static func requestAccess() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.denied }
    }

    /// `date`: when the photo was taken; nil leaves it to the file's metadata, else to now.
    static func save(_ data: Data, takenAt date: Date? = nil) async throws {
        try await requestAccess()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let date { request.creationDate = date }
            request.addResource(with: .photo, data: data, options: nil)
        }
    }
}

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
        case restricted

        init?(_ status: PHAuthorizationStatus) {
            switch status {
            case .authorized, .limited: return nil
            case .restricted: self = .restricted
            default: self = .denied
            }
        }

        var errorDescription: String? {
            switch self {
            case .denied: String(localized: "Allow Emulsion to add photos in Settings to save exports.", bundle: .module)
            case .restricted:
                String(localized: "Adding to Photos is restricted on this device, for example by Screen Time.", bundle: .module)
            }
        }
    }

    /// Asks the first time; later calls answer at once.
    static func requestAccess() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        if let failure = Failure(status) { throw failure }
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

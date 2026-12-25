import Foundation
import Photos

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

    static func save(_ data: Data) async throws {
        try await requestAccess()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }
}

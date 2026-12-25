import EmulsionKit
import LockedCameraCapture
import SwiftUI

extension View {
    /// Keeps the Lock Screen camera on the app's recipe and resolution, and brings its photos into the library.
    func lockedCaptures(store: PhotoStore, settings: AppSettings) -> some View {
        task { await importLockedCaptures(into: store) }
            .task(id: settings.lockedCapture) {
                let context = settings.lockedCapture.encoded().map(OpenCameraIntent.AppContext.init)
                try? await OpenCameraIntent.updateAppContext(context)
            }
    }
}

@MainActor
private func importLockedCaptures(into store: PhotoStore) async {
    let manager = LockedCameraCaptureManager.shared
    for await update in manager.sessionContentUpdates {
        let sessions: [URL] =
            switch update {
            case .initial(let urls): urls
            case .added(let url): [url]
            case .removed: []
            @unknown default: []
            }
        for session in sessions where await store.importLockedCaptures(from: session) {
            // Kept if this fails; importing it again adds nothing.
            try? await manager.invalidateSessionContent(at: session)
        }
    }
}

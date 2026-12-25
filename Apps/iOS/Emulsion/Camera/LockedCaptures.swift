import EmulsionKit
import LockedCameraCapture
import SwiftUI

extension View {
    /// Keeps the Lock Screen camera on the app's recipe and resolution, and brings its photos into the library.
    func lockedCaptures(store: PhotoStore, settings: AppSettings) -> some View {
        modifier(LockedCaptures(store: store, settings: settings))
    }
}

private struct LockedCaptures: ViewModifier {
    let store: PhotoStore
    let settings: AppSettings

    @Environment(\.scenePhase) private var scenePhase
    private let manager = LockedCameraCaptureManager.shared

    func body(content: Content) -> some View {
        content
            .task { await importNewSessions() }
            .onChange(of: scenePhase) { _, phase in
                // Tries sessions again whose import failed, such as on a full disk.
                if phase == .active { importSessions(manager.sessionContentURLs) }
            }
            .task(id: settings.lockedCapture) {
                let context = settings.lockedCapture.encoded().map(OpenCameraIntent.AppContext.init)
                try? await OpenCameraIntent.updateAppContext(context)
            }
    }

    private func importNewSessions() async {
        for await update in manager.sessionContentUpdates {
            switch update {
            case .initial(let sessions): importSessions(sessions)
            case .added(let session): importSessions([session])
            case .removed(let session): store.forgetLockedCaptures(from: session)
            @unknown default: break
            }
        }
    }

    /// In its own task, so closing the window doesn't cancel an import.
    private func importSessions(_ sessions: [URL]) {
        Task {
            for session in sessions where await store.importLockedCaptures(from: session) {
                // The system offers the session again if this fails; importing it again adds nothing.
                guard (try? await manager.invalidateSessionContent(at: session)) != nil else { continue }
                store.forgetLockedCaptures(from: session)
            }
        }
    }
}

import AVKit
import EmulsionKit
import EmulsionUI
import LockedCameraCapture
import SwiftUI

/// The app's camera on the Lock Screen. Photos stay in the session's folder until the app imports them after unlocking.
struct LockedCameraScreen: View {
    let session: LockedCameraCaptureSession

    @State private var camera: LockedCamera?
    @Namespace private var libraryTransition

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let camera {
                CameraContent(model: camera.model, transition: libraryTransition, openLibrary: openApp, openLatestPhoto: openApp)
                    .libraryErrorAlert(camera.store)
                    .environment(camera.store)
                    .environment(camera.settings)
                    .environment(camera.savedLooks)
                    // iOS ends the extension unless its camera answers the hardware buttons.
                    .onCameraCaptureEvent { event in
                        if event.phase == .ended { Task { await camera.model.capture() } }
                    }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .task {
            let camera = await LockedCamera(session: session)
            self.camera = camera
            await camera.model.start()
        }
        .onDisappear {
            Task { [camera] in await camera?.model.stop() }
        }
    }

    /// The system asks the person to unlock first; staying locked leaves the camera open.
    private func openApp() {
        Task { try? await session.openApplication(for: NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)) }
    }
}

@MainActor
private struct LockedCamera {
    let store: PhotoStore
    let settings = AppSettings()
    /// Always empty: the extension can't read the app's saved looks.
    let savedLooks = RecipeStore()
    let model: CameraModel

    init(session: LockedCameraCaptureSession) async {
        if let context = try? await OpenCameraIntent.appContext, let handedOver = LockedCaptureSettings(encoded: context.captureSettings) {
            settings.apply(handedOver)
        }
        store = PhotoStore(lockedCaptureSession: session.sessionContentURL)
        model = CameraModel(source: CameraScreen.makeSource(), store: store, settings: settings)
    }
}

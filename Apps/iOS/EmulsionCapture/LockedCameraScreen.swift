import AVKit
import EmulsionKit
import EmulsionUI
import LockedCameraCapture
import SwiftUI

/// The app's camera on the Lock Screen. Photos stay in the session's folder until the app imports them after unlocking.
struct LockedCameraScreen: View {
    let session: LockedCameraCaptureSession

    /// Set once it has the app's settings: a photo taken earlier would be stored with the wrong recipe.
    @State private var camera: LockedCamera?
    @Namespace private var libraryTransition

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let camera {
                CameraContent(
                    model: camera.model, showsLibrary: false, transition: libraryTransition, openLibrary: openApp, openLatestPhoto: openApp
                )
                    .environment(camera.store)
                    .environment(camera.settings)
                    .environment(camera.savedLooks)
            }
        }
        // iOS ends the extension unless something answers the hardware buttons, so this does while the camera can't.
        .onCameraCaptureEvent(isEnabled: !cameraAnswersButtons) { _ in }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .task {
            let camera = LockedCamera(session: session)
            async let started: Void = camera.model.start()
            await camera.receiveSettings()
            self.camera = camera
            await started
        }
        .onDisappear {
            Task { [camera] in await camera?.model.stop() }
        }
    }

    /// Matches when `CameraContent` takes the presses.
    private var cameraAnswersButtons: Bool {
        guard let camera else { return false }
        return camera.model.handlesHardwareShutter && camera.store.lastError == nil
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

    init(session: LockedCameraCaptureSession) {
        store = PhotoStore(lockedCaptureSession: session.sessionContentURL)
        model = CameraModel(store: store, settings: settings)
    }

    func receiveSettings() async {
        guard let context = try? await OpenCameraIntent.appContext, let handedOver = LockedCaptureSettings(encoded: context.captureSettings)
        else { return }
        settings.apply(handedOver)
    }
}

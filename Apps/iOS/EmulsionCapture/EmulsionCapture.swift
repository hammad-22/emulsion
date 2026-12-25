import ExtensionKit
import LockedCameraCapture
import SwiftUI

@main
struct EmulsionCapture: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockedCameraScreen(session: session)
        }
    }
}

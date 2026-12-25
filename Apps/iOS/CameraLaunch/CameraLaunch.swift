import Observation

/// Requests from outside the app to show the camera, whatever is on screen.
@MainActor @Observable
final class CameraLaunch {
    /// Shared because the system creates `OpenCameraIntent` itself, in whichever process it chooses.
    static let shared = CameraLaunch()

    private(set) var requestCount = 0

    func openCamera() { requestCount += 1 }
}

import Observation

/// Requests from outside the app to show the camera, whatever is on screen.
@MainActor @Observable
final class CameraLaunch {
    private(set) var requestCount = 0

    func openCamera() { requestCount += 1 }
}

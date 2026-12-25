import AppIntents

/// Opens the camera from the Lock Screen, Control Center, the Action button or Camera Control. The system runs the app
/// when the iPhone is unlocked and the capture extension when it's locked.
struct OpenCameraIntent: CameraCaptureIntent {
    struct AppContext: Codable, Sendable {
        /// `LockedCaptureSettings`, encoded so the control doesn't link EmulsionKit.
        let captureSettings: Data
    }

    static let title: LocalizedStringResource = "Open Camera"
    static let description = IntentDescription("Opens the Emulsion camera, ready to shoot.")

    @Dependency private var launch: CameraLaunch

    @MainActor
    func perform() async throws -> some IntentResult {
        launch.openCamera()
        return .result()
    }
}

/// The device's exposure before single-shot dark frames, and how to put it back (MOV-158). Re-setting `.locked` or
/// `.custom` alone would keep the dark frame's duration and ISO, so those come back as a custom exposure first.
struct ExposureRestore: Equatable, Sendable {
    /// `AVCaptureDevice.ExposureMode`, which macOS doesn't have.
    enum Mode: Equatable, Sendable {
        case locked, autoExpose, continuousAutoExposure, custom
    }

    enum Action: Equatable, Sendable {
        /// Set the custom exposure, then lock once it applies when `thenLock`.
        case custom(DarkFramePlan.Exposure, thenLock: Bool)
        /// Set an automatic mode, which meters again.
        case automatic(Mode)
    }

    let mode: Mode
    let exposure: DarkFramePlan.Exposure
    let targetBias: Float

    /// The exposure target bias comes back with every action.
    var action: Action {
        switch mode {
        case .locked: .custom(exposure, thenLock: true)
        case .custom: .custom(exposure, thenLock: false)
        case .autoExpose, .continuousAutoExposure: .automatic(mode)
        }
    }
}

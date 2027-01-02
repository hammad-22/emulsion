import Foundation

/// Debug launch arguments, mirrored in `EmulsionUITests/LaunchArgument.swift`.
enum LaunchArgument {
    static let componentGallery = "--component-gallery"
    static let library = "--library"
    static let sampleLibrary = "--sample-library"
    static let sampleGrid = "--sample-grid"
    /// With `library`: imports three photos, seconds apart; the second can't be read.
    static let slowImport = "--slow-import"
    static let slowBatch = "--slow-batch"
    /// Reports an auto-save error 15 seconds after launch, time enough to open another screen.
    static let autoSaveError = "--auto-save-error"
    /// With `autoSaveError`: a camera error 2 seconds after it.
    static let thenCameraError = "--then-camera-error"
    static let reservedRegions = "--reserved-regions"
    static let viewfinderTiming = "--viewfinder-timing"
    /// Read as a `UserDefaults` key: launch with `-camera-scenario <name>`.
    static let cameraScenario = "camera-scenario"

    static func isPresent(_ argument: String) -> Bool {
        ProcessInfo.processInfo.arguments.contains(argument)
    }
}

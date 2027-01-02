/// The app's debug launch arguments, mirroring `Emulsion/Shared/LaunchArgument.swift`.
enum LaunchArgument {
    static let componentGalleryArguments = ["--component-gallery"]
    static let libraryArguments = ["--library"]
    static let sampleLibraryArgument = "--sample-library"
    static let reservedRegions = "--reserved-regions"
    static let sampleGrid = "--sample-grid"
    static let slowImport = "--slow-import"
    static let slowBatch = "--slow-batch"
    static let autoSaveErrorArguments = ["--auto-save-error"]
    static let thenCameraError = "--then-camera-error"

    static func cameraScenarioArguments(_ name: String) -> [String] { ["-camera-scenario", name] }
}

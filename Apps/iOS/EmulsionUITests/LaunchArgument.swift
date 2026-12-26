/// The app's debug launch arguments, mirroring `Emulsion/Shared/LaunchArgument.swift`.
enum LaunchArgument {
    static let componentGalleryArguments = ["--component-gallery"]
    static let libraryArguments = ["--library"]
    static let sampleLibraryArgument = "--sample-library"
    static let reservedRegions = "--reserved-regions"
    static let sampleGrid = "--sample-grid"

    static func cameraScenarioArguments(_ name: String) -> [String] { ["-camera-scenario", name] }
}

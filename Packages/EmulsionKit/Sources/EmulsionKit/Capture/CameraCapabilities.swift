import Foundation

public struct CameraCapabilities: Sendable, Equatable {
    public let lenses: [LensOption]
    public let lens: CameraLens
    public let zoomFactor: Double
    public let rawFormat: RAWFormat
    public let flashModes: [CameraFlashMode]
    public let exposure: CameraExposure?
    /// 48 MP as well as 12 MP.
    public let supportsFullResolution: Bool
    /// Read when the camera started or switched lens; `CameraModel.darkFrameCapabilities()` reads them again.
    public let darkFrames: DarkFrameCapabilities?

    init(
        lenses: [LensOption], lens: CameraLens, zoomFactor: Double = 1, rawFormat: RAWFormat,
        supportsFullResolution: Bool, exposure: CameraExposure? = nil, flashModes: [CameraFlashMode] = [.off],
        darkFrames: DarkFrameCapabilities? = nil
    ) {
        self.lenses = lenses
        self.lens = lens
        self.zoomFactor = zoomFactor
        self.rawFormat = rawFormat
        self.exposure = exposure
        self.flashModes = flashModes
        self.supportsFullResolution = supportsFullResolution
        self.darkFrames = darkFrames
    }

    public func resolution(for requested: AppSettings.Resolution, flashMode: CameraFlashMode = .off) -> AppSettings.Resolution {
        supportsFullResolution && flashMode != .on ? requested : .standard
    }
}

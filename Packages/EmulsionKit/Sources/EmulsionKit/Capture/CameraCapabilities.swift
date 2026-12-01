import Foundation

public struct CameraCapabilities: Sendable, Equatable {
    public let lenses: [LensOption]
    public let lens: CameraLens
    public let zoomFactor: Double
    public let rawFormat: RAWFormat
    /// 48 MP as well as 12 MP.
    public let supportsFullResolution: Bool
    /// Read when the camera started or switched lens; `CameraModel.darkFrameCapabilities()` reads them again.
    public let darkFrames: DarkFrameCapabilities?

    init(
        lenses: [LensOption], lens: CameraLens, zoomFactor: Double = 1, rawFormat: RAWFormat, supportsFullResolution: Bool,
        darkFrames: DarkFrameCapabilities? = nil
    ) {
        self.lenses = lenses
        self.lens = lens
        self.zoomFactor = zoomFactor
        self.rawFormat = rawFormat
        self.supportsFullResolution = supportsFullResolution
        self.darkFrames = darkFrames
    }

    public func resolution(for requested: AppSettings.Resolution) -> AppSettings.Resolution {
        supportsFullResolution ? requested : .standard
    }
}

import Foundation

/// What the main shot asks the camera for. Made from the resolution alone, so dark frames can never change it.
struct PhotoRequest: Equatable, Sendable {
    let rawFormat: RAWFormat
    let dimensions: PhotoDimensions?
    /// Bayer RAW must prioritize speed; ProRAW may use quality (AVCapturePhotoOutput.h, RAW rules).
    var prioritizesSpeed: Bool { rawFormat == .bayer }

    static func main(_ resolution: AppSettings.Resolution, rawFormat: RAWFormat, supported: [PhotoDimensions]) -> PhotoRequest {
        PhotoRequest(rawFormat: rawFormat, dimensions: PhotoDimensions.choose(resolution, from: supported))
    }
}

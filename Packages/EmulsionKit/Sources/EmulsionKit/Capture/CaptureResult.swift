import Foundation

/// A stored capture and how it was taken. `PhotoRecord` itself doesn't keep `info`.
public struct CaptureResult: Equatable, Sendable {
    public let photo: PhotoRecord
    public let info: CaptureInfo
}

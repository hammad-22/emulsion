import EmulsionKit
import Foundation

/// Another frame of the same shutter press (`CaptureInfo.Pair`).
public struct LabPairMate: Hashable, Sendable {
    public let id: PhotoRecord.ID
    /// 0 is the frame taken first.
    public let index: Int
    /// From the pair's first frame to this one; nil for the first.
    public let gapSeconds: Double?
}

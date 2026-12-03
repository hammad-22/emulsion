import Foundation

public struct CapturedPhoto: Sendable {
    public let data: Data
    public let fileExtension: String
    public internal(set) var info: CaptureInfo
    /// The camera's clock at capture, in seconds; only differences between frames mean anything.
    let timestampSeconds: Double?

    /// When this frame was taken, kept without its bytes.
    var moment: Moment { Moment(timestampSeconds: timestampSeconds, capturedAt: info.capturedAt) }

    struct Moment {
        let timestampSeconds: Double?
        let capturedAt: Date

        /// From `earlier` to this moment, by the camera's clock, else by the delivery dates.
        func seconds(since earlier: Moment) -> Double {
            guard let timestampSeconds, let earlierTimestamp = earlier.timestampSeconds else {
                return capturedAt.timeIntervalSince(earlier.capturedAt)
            }
            return timestampSeconds - earlierTimestamp
        }

        /// The gap from a pair's first frame to this one; nil (unknown) unless positive and finite, since a
        /// zero-shutter-lag frame may carry a timestamp from before the first frame (Packages/EmulsionKit/NOTES.md, "Lab").
        func pairGap(since first: Moment) -> Double? {
            let seconds = seconds(since: first)
            return seconds.isFinite && seconds > 0 ? seconds : nil
        }
    }
}

import EmulsionCore
import Foundation

public struct CapturedPhoto: Sendable {
    public let data: Data
    public let fileExtension: String
    public internal(set) var info: CaptureInfo
    /// The camera's clock at capture, in seconds; only differences between frames mean anything.
    let timestampSeconds: Double?
    /// The main frame's Exif exposure on the capture clock, as dark frames are measured against it; nil when the camera
    /// didn't report it.
    public let exposure: CapturedExposure?
    /// Darker RAW frames for measuring the main frame's clipped light (MOV-158), held in memory only, never stored.
    public let darkFrames: [CapturedDarkFrame]
    /// Nil when no dark frames were asked for.
    public let highlightReport: HighlightCaptureReport?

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

    init(
        data: Data, fileExtension: String, info: CaptureInfo, timestampSeconds: Double?, exposure: CapturedExposure? = nil,
        darkFrames: [CapturedDarkFrame] = [], highlightReport: HighlightCaptureReport? = nil
    ) {
        self.data = data
        self.fileExtension = fileExtension
        self.info = info
        self.timestampSeconds = timestampSeconds
        self.exposure = exposure
        self.darkFrames = darkFrames
        self.highlightReport = highlightReport
    }

    /// The dark frames as the engine measures them: stops from both frames' Exif, else the planned stops.
    var measurableDarkFrames: [DarkFrame] {
        darkFrames.map { frame in
            let stops = exposure.flatMap { frame.exposure.stops(darkerThan: $0) } ?? frame.plannedStops
            return DarkFrame(data: frame.data, exposureStops: stops)
        }
    }
}

/// A Bayer RAW frame taken darker than the main frame right after it (MOV-158).
public struct CapturedDarkFrame: Sendable {
    public let data: Data
    public let exposure: CapturedExposure
    public let plannedStops: Double
}

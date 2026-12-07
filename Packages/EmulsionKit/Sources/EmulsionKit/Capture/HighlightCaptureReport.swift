import Foundation

/// How a photo's dark frames were taken (MOV-158), for a debug screen and the device check. Stored with the photo.
public struct HighlightCaptureReport: Codable, Equatable, Sendable {
    /// Why fewer dark frames than asked for were taken.
    public enum Issue: String, Codable, Sendable {
        /// The camera wasn't running or had no lens.
        case cameraNotReady
        /// No Bayer RAW format beside the main one.
        case noBayerRAW
        /// Bayer RAW needs a zoom factor of 1 (AVCapturePhotoOutput.h).
        case zoomed
        /// `maxBracketedCapturePhotoCount` is 0 in this configuration.
        case bracketUnsupported
        /// The bracket allows fewer frames than asked for: the lighter ones were taken.
        case bracketTruncated
        /// The device has no custom exposure mode, which single shots need.
        case customExposureUnsupported
        /// The capture itself failed; `failure` says how.
        case captureFailed
        /// The camera delivered fewer frames than it was asked for.
        case incompleteDelivery
        /// The dark frames didn't finish within `DarkFrameDeadline.timeout`; the main photo was kept without them.
        case darkFramesTimedOut
        /// The main shot used the flash, which lights only that frame, so dark frames would not measure the same light.
        case flashUsed
    }

    public struct Frame: Codable, Equatable, Sendable {
        public let requestedStops: Double
        public let plannedStops: Double
        public let plannedExposureSeconds: Double
        public let plannedISO: Double
        /// Nil when the frame never arrived.
        public let delivered: CapturedExposure?
        /// Stops darker than the main frame from both frames' Exif.
        public let exifStops: Double?
        public let millisecondsAfterMain: Double?
    }

    public let requested: HighlightBracket
    /// `.off` when no dark frame was taken.
    public let modeUsed: HighlightBracket.Mode
    public let issue: Issue?
    public let failure: String?
    /// The device's exposure the plan started from, and its lens aperture (f-number).
    public let deviceExposureSeconds: Double?
    public let deviceISO: Double?
    public let lensAperture: Double?
    public let main: CapturedExposure?
    public let frames: [Frame]
    /// From the main frame's delivery to the last dark frame's.
    public let addedCaptureMilliseconds: Double

    init(
        requested: HighlightBracket, modeUsed: HighlightBracket.Mode, issue: Issue? = nil, failure: String? = nil,
        device: (exposure: DarkFramePlan.Exposure, lensAperture: Double)? = nil, main: CapturedExposure?,
        planned: [DarkFramePlan.Frame] = [], delivered: [CapturedExposure?] = [], addedCaptureMilliseconds: Double = 0
    ) {
        self.requested = requested
        self.modeUsed = modeUsed
        self.issue = issue
        self.failure = failure
        deviceExposureSeconds = device?.exposure.seconds
        deviceISO = device?.exposure.iso
        lensAperture = device?.lensAperture
        self.main = main
        frames = planned.enumerated().map { i, plan in
            let exposure = delivered.indices.contains(i) ? delivered[i] : nil
            return Frame(
                requestedStops: plan.requestedStops, plannedStops: plan.plannedStops,
                plannedExposureSeconds: plan.exposure.seconds, plannedISO: plan.exposure.iso, delivered: exposure,
                exifStops: main.flatMap { main in exposure?.stops(darkerThan: main) },
                millisecondsAfterMain: exposure?.milliseconds(after: main))
        }
        self.addedCaptureMilliseconds = addedCaptureMilliseconds
    }

    /// A capture that took no dark frame.
    static func unavailable(_ issue: Issue, requested: HighlightBracket, main: CapturedExposure?) -> HighlightCaptureReport {
        HighlightCaptureReport(requested: requested, modeUsed: .off, issue: issue, main: main)
    }
}

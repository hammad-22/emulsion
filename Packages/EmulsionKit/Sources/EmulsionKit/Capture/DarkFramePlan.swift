import Foundation

/// The exposure of each dark frame (MOV-158): shorter first, then a lower ISO, never another aperture, since a dark
/// frame must see the main frame's lens opening (the target phone's aperture is mechanical and variable).
struct DarkFramePlan: Equatable, Sendable {
    struct Exposure: Equatable, Sendable {
        let seconds: Double
        let iso: Double
    }

    struct Limits: Equatable, Sendable {
        let minSeconds: Double
        let maxSeconds: Double
        let minISO: Double
        let maxISO: Double
    }

    struct Frame: Equatable, Sendable {
        let requestedStops: Double
        /// What the planned exposure reaches against the current one; less than requested when the limits stop it.
        let plannedStops: Double
        let exposure: Exposure
    }

    let frames: [Frame]

    /// One frame per requested stop count, lighter first; each stays within `limits`.
    init(current: Exposure, limits: Limits, requestedStops: [Double]) {
        let current = Exposure(
            seconds: min(max(current.seconds, limits.minSeconds), limits.maxSeconds),
            iso: min(max(current.iso, limits.minISO), limits.maxISO))
        let light = current.seconds * current.iso
        frames = requestedStops.filter { $0.isFinite && $0 > 0 }.sorted().map { stops in
            let target = light / exp2(stops)
            let seconds = max(limits.minSeconds, min(current.seconds, target / current.iso))
            let iso = max(limits.minISO, min(current.iso, target / seconds))
            return Frame(requestedStops: stops, plannedStops: log2(light / (seconds * iso)), exposure: Exposure(seconds: seconds, iso: iso))
        }
    }
}

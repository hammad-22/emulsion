import Foundation

/// Darker RAW frames taken right after the main shot, to measure how bright its clipped lights really were (MOV-158).
/// See Packages/EmulsionKit/NOTES.md, "HighlightBracket".
public struct HighlightBracket: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable, CaseIterable {
        case off
        /// One manual-exposure bracket request: the frames come back to back.
        case bracket
        /// One plain capture per frame with the device locked to its exposure; the viewfinder darkens briefly.
        case singleShots
    }

    public var mode: Mode
    /// Stops darker than the main frame, one per dark frame.
    public var darkFrameStops: [Double]

    public init(mode: Mode, darkFrameStops: [Double]) {
        self.mode = mode
        self.darkFrameStops = darkFrameStops
    }

    public static let off = HighlightBracket(mode: .off, darkFrameStops: [])
    /// MOV-158's Poly Haven measurement (simulated metering, not a device measurement): one frame 8 stops darker
    /// measures daylight fully; night lamp cores need about 10, so two frames span both.
    public static let oneFrame = HighlightBracket(mode: .bracket, darkFrameStops: [8])
    public static let twoFrames = HighlightBracket(mode: .bracket, darkFrameStops: [5, 10])

    /// The frames to take, lighter first; none when off.
    var requestedStops: [Double] {
        mode == .off ? [] : darkFrameStops.filter { $0.isFinite && $0 > 0 }.sorted()
    }

    public var isOn: Bool { !requestedStops.isEmpty }
}

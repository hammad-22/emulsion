import CoreGraphics
import Observation

/// What was last measured from a viewer's frames. A reading that finishes late never replaces a newer frame's.
@MainActor @Observable final class FrameReading<Value: Sendable> {
    private(set) var value: Value?
    /// The frame shown couldn't be measured.
    private(set) var failed = false
    @ObservationIgnored private var order = RenderOrder()

    func update(_ frame: CGImage?, measure: (CGImage) async throws -> Value) async {
        let ticket = order.begin()
        var measured: Value?
        if let frame { measured = try? await measure(frame) }
        guard order.shouldShow(ticket) else { return }
        value = measured
        failed = frame != nil && measured == nil
    }
}

import CoreGraphics
import EmulsionCore
import Foundation

/// What a photo view renders besides the plain edit: the engine tuning, what to show while comparing, and one effect
/// alone. Built only from engine types, so shared views can take a lab build's render (MOV-179) without linking it.
/// `standard` renders exactly as the main app does.
public struct RenderVariant: Hashable, Sendable {
    public var tuning: LabTuning = .approved
    /// Shown instead of the original while holding or comparing; nil shows the original.
    public var comparison: Comparison? = nil
    /// One effect alone, amplified by `isolationGainStops`; nil is the whole render. Applies to the edit, never the
    /// comparison, and only to the film process: a digicam edit renders whole.
    public var isolating: LabIsolatedEffect? = nil
    /// In stops (`LabIsolatedEffect.gainStopsRange`).
    public var isolationGainStops = 0.0

    /// An edit and tuning to render in place of the original.
    public struct Comparison: Hashable, Sendable {
        public var adjustments: Adjustments
        public var tuning: LabTuning

        public init(adjustments: Adjustments, tuning: LabTuning = .approved) {
            self.adjustments = adjustments
            self.tuning = tuning
        }
    }

    public init(
        tuning: LabTuning = .approved, comparison: Comparison? = nil, isolating: LabIsolatedEffect? = nil,
        isolationGainStops: Double = 0
    ) {
        self.tuning = tuning
        self.comparison = comparison
        self.isolating = isolating
        self.isolationGainStops = isolationGainStops
    }

    public static let standard = RenderVariant()

    public var isStandard: Bool { self == .standard }

    /// Whether `adjustments` render as the whole edit, so the edit's cached renders can stand in for it.
    public func rendersWholeEdit(of adjustments: Adjustments) -> Bool {
        effectAlone(in: adjustments) == nil
    }

    /// The effect to render alone; nil for the whole edit. The digicam process has no one-effect views.
    func effectAlone(in adjustments: Adjustments) -> LabIsolatedEffect? {
        adjustments.process == .film ? isolating : nil
    }
}

extension RenderService {
    /// The preview for `variant`: with nothing isolated, exactly `image(_:_:maxDimension:tuning:)`.
    public nonisolated func image(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, variant: RenderVariant
    ) async throws -> CGImage {
        try await refinableImage(url, adjustments, maxDimension: maxDimension, variant: variant).image
    }

    /// `image(_:_:maxDimension:variant:)` and, if it was made without the photo's measured clipped light, the
    /// measurement to await, for the whole render and one effect alike. One effect alone is never cached. The digicam
    /// process has no one-effect views, so a digicam edit renders whole.
    public nonisolated func refinableImage(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, variant: RenderVariant
    ) async throws -> (image: CGImage, refinement: Task<Void, Never>?) {
        guard let effect = variant.effectAlone(in: adjustments) else {
            return try await refinableImage(url, adjustments, maxDimension: maxDimension, tuning: variant.tuning)
        }
        return try await refinableIsolatedImage(
            url, adjustments, maxDimension: maxDimension, isolating: effect, gainStops: variant.isolationGainStops,
            tuning: variant.tuning)
    }
}

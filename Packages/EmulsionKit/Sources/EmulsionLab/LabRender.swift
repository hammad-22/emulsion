import EmulsionCore
import EmulsionKit
import Foundation

/// What a lab screen hands its photo views (MOV-179): the tuning to render with, what to show instead of the original
/// while holding, and how to draw it. `standard` renders exactly as the main app does.
public struct LabRender: Hashable, Sendable {
    public var tuning: LabTuning = .approved
    /// Shown instead of the original while holding or comparing; nil shows the original.
    public var comparison: LabEdit? = nil
    public var view: LabViewMode = .normal
    /// Amplifies a one-effect view, in stops (`LabIsolatedEffect.gainStopsRange`).
    public var viewGainStops = 0.0

    public init(tuning: LabTuning = .approved, comparison: LabEdit? = nil, view: LabViewMode = .normal, viewGainStops: Double = 0) {
        self.tuning = tuning
        self.comparison = comparison
        self.view = view
        self.viewGainStops = viewGainStops
    }

    public static let standard = LabRender()

    public var isStandard: Bool { self == .standard }

    /// The same render in engine types only, for shared photo views (`RenderedPhoto`) that never link the lab.
    public var variant: RenderVariant {
        RenderVariant(
            tuning: tuning,
            comparison: comparison.map { RenderVariant.Comparison(adjustments: $0.adjustments, tuning: $0.tuning) },
            isolating: view.isolatedEffect, isolationGainStops: viewGainStops)
    }
}

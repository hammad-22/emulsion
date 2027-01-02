import EmulsionKit
import SwiftUI

/// Which scopes and loupe a viewer shows. Kept by the window, so they stay on from photo to photo. A reference, so key handlers
/// read the live choice (Apps/macOS/AGENTS.md, "PhotoSelection").
@MainActor @Observable public final class ScopeDisplay {
    public enum Panel: CaseIterable, Sendable {
        case histogram, waveform, parade, vectorscope
    }

    public var panel = Panel.histogram
    public var showsFalseColor = false
    public var showsLoupe = false

    public init() {}
}

extension ScopeDisplay.Panel {
    var title: LocalizedStringKey {
        switch self {
        case .histogram: "Histogram"
        case .waveform: "Waveform"
        case .parade: "Parade"
        case .vectorscope: "Vector"
        }
    }

    /// Nil for the histogram, which `PreviewScope` measures with every frame.
    var kind: ScopeKind? {
        switch self {
        case .histogram: nil
        case .waveform: .waveform
        case .parade: .parade
        case .vectorscope: .vectorscope
        }
    }
}

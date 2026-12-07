import EmulsionCore
import EmulsionKit
import Foundation

/// How the lab draws the photo (MOV-179): the whole render, or what one effect adds, shown around mid-gray
/// (`Renderer.render(_:_:isolating:gainStops:tuning:)`).
public enum LabViewMode: String, CaseIterable, Codable, Sendable {
    case normal, halationOnly, grainOnly, lightLeakOnly

    public var title: String {
        switch self {
        case .normal: "Normal"
        case .halationOnly: "Halation only"
        case .grainOnly: "Grain only"
        case .lightLeakOnly: "Light leak only"
        }
    }

    /// The effect shown alone; nil for the whole render.
    public var isolatedEffect: LabIsolatedEffect? {
        switch self {
        case .normal: nil
        case .halationOnly: .halation
        case .grainOnly: .grain
        case .lightLeakOnly: .lightLeak
        }
    }
}

import EmulsionCore
import Foundation
import Observation

@MainActor @Observable
public final class AppSettings {
    /// Raw values are stored here and in `CaptureInfo`; never rename them.
    public enum Resolution: String, Codable, CaseIterable, Identifiable, Sendable {
        case standard, full
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .standard: String(localized: "12 MP", bundle: .module, comment: "Capture resolution in megapixels")
            case .full: String(localized: "48 MP", bundle: .module, comment: "Capture resolution in megapixels")
            }
        }
    }

    private enum Key {
        static let autoSave = "autoSave", format = "format", resolution = "resolution", recipe = "cameraRecipe"
        static let captureFormat = "captureFormat"
    }

    public var autoSave: Bool { didSet { defaults.set(autoSave, forKey: Key.autoSave) } }
    public var format: Renderer.ExportFormat { didSet { defaults.set(format.rawValue, forKey: Key.format) } }
    public var resolution: Resolution { didSet { defaults.set(resolution.rawValue, forKey: Key.resolution) } }
    public var captureFormat: CaptureFormatChoice { didSet { defaults.set(captureFormat.rawValue, forKey: Key.captureFormat) } }
    /// A snapshot, so it survives the recipe being deleted from the saved looks.
    public var recipe: Recipe { didSet { defaults.set(try? recipe.encoded(), forKey: Key.recipe) } }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoSave = defaults.bool(forKey: Key.autoSave)
        format = Renderer.ExportFormat(rawValue: defaults.string(forKey: Key.format) ?? "") ?? .heic
        resolution = Resolution(rawValue: defaults.string(forKey: Key.resolution) ?? "") ?? .standard
        captureFormat = CaptureFormatChoice(rawValue: defaults.string(forKey: Key.captureFormat) ?? "") ?? .automatic
        recipe = defaults.data(forKey: Key.recipe).flatMap { try? Recipe.decode($0) } ?? Self.defaultRecipe
    }

    static var defaultRecipe: Recipe {
        guard let first = CuratedLooks.recipes.first else {
            preconditionFailure("Emulsion ships curated looks")
        }
        return first
    }
}

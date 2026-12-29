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
        static let showsContactSheet = "showsContactSheet"
        static let autoSave = "autoSave", format = "format", resolution = "resolution", recipe = "cameraRecipe"
        static let highlightBracket = "highlightBracket", rendersMeasuredHighlights = "rendersMeasuredHighlights"
        static let captureFormat = "captureFormat", showsOuterDisplayPreview = "showsOuterDisplayPreview"
        static let includeLocationOnExport = "includeLocationOnExport", capturesToSave = "capturesToSave"
    }

    /// Captures are also added to Photos (`CaptureAutoSaver`). Turn it on with `turnOnAutoSave()`, which asks for access.
    public internal(set) var autoSave: Bool { didSet { defaults.set(autoSave, forKey: Key.autoSave) } }
    /// The library as a contact sheet of rolls (`PhotoRoll`) instead of one grid.
    public var showsContactSheet: Bool { didSet { defaults.set(showsContactSheet, forKey: Key.showsContactSheet) } }
    public var format: Renderer.ExportFormat { didSet { defaults.set(format.rawValue, forKey: Key.format) } }
    public var resolution: Resolution { didSet { defaults.set(resolution.rawValue, forKey: Key.resolution) } }
    public var captureFormat: CaptureFormatChoice { didSet { defaults.set(captureFormat.rawValue, forKey: Key.captureFormat) } }
    /// The viewfinder and shutter on an open iPhone Duo's outer display, for the person being photographed.
    public var showsOuterDisplayPreview: Bool {
        didSet { defaults.set(showsOuterDisplayPreview, forKey: Key.showsOuterDisplayPreview) }
    }
    /// Whether exported photos include the original file's GPS location (MOV-91); off by default (MOV-126).
    public var includeLocationOnExport: Bool {
        didSet { defaults.set(includeLocationOnExport, forKey: Key.includeLocationOnExport) }
    }
    /// A snapshot, so it survives the recipe being deleted from the saved looks.
    public var recipe: Recipe { didSet { defaults.set(try? recipe.encoded(), forKey: Key.recipe) } }

    /// Dark frames after each in-app capture (MOV-158); off by default. Their maps are stored even while renders
    /// don't use them.
    public var highlightBracket: HighlightBracket {
        didSet { defaults.set(try? JSONEncoder().encode(highlightBracket), forKey: Key.highlightBracket) }
    }
    /// Renders use stored highlight energy maps (MOV-158). Off until the measured path is calibrated on a device.
    public var rendersMeasuredHighlights: Bool {
        didSet {
            defaults.set(rendersMeasuredHighlights, forKey: Key.rendersMeasuredHighlights)
            renderService.rendersMeasuredHighlights = rendersMeasuredHighlights
        }
    }

    /// Captures `CaptureAutoSaver` hasn't developed yet, oldest first, kept so leaving the app doesn't lose them.
    var capturesToSave: [PhotoRecord.ID] {
        didSet { defaults.set(capturesToSave.map(\.uuidString), forKey: Key.capturesToSave) }
    }

    private let defaults: UserDefaults
    private let renderService: RenderService

    /// `renderService` follows `rendersMeasuredHighlights`; the app has one, as `PhotoStore()` uses.
    public init(defaults: UserDefaults = .standard, renderService: RenderService = .shared) {
        self.defaults = defaults
        self.renderService = renderService
        highlightBracket =
            defaults.data(forKey: Key.highlightBracket).flatMap { try? JSONDecoder().decode(HighlightBracket.self, from: $0) } ?? .off
        rendersMeasuredHighlights = defaults.bool(forKey: Key.rendersMeasuredHighlights)
        autoSave = defaults.bool(forKey: Key.autoSave)
        capturesToSave = (defaults.stringArray(forKey: Key.capturesToSave) ?? []).compactMap(UUID.init)
        showsContactSheet = defaults.bool(forKey: Key.showsContactSheet)
        format = Renderer.ExportFormat(rawValue: defaults.string(forKey: Key.format) ?? "") ?? .heic
        resolution = Resolution(rawValue: defaults.string(forKey: Key.resolution) ?? "") ?? .standard
        captureFormat = CaptureFormatChoice(rawValue: defaults.string(forKey: Key.captureFormat) ?? "") ?? .automatic
        showsOuterDisplayPreview = defaults.object(forKey: Key.showsOuterDisplayPreview) as? Bool ?? true
        includeLocationOnExport = defaults.bool(forKey: Key.includeLocationOnExport)
        recipe = defaults.data(forKey: Key.recipe).flatMap { try? Recipe.decode($0) }.map(Self.withCurrentName) ?? Self.defaultRecipe
        renderService.rendersMeasuredHighlights = rendersMeasuredHighlights
    }

    /// Asks for add-only Photos access now rather than at the first capture; without it auto-save stays off.
    public func turnOnAutoSave() async throws {
        try await turnOnAutoSave(requestingAccess: PhotoLibrarySaver.requestAccess)
    }

    func turnOnAutoSave(requestingAccess: () async throws -> Void) async throws {
        autoSave = true
        do { try await requestingAccess() } catch {
            autoSave = false
            throw error
        }
    }

    /// Also drops the captures still waiting.
    public func turnOffAutoSave() {
        autoSave = false
        capturesToSave = []
    }

    /// A curated look saved before it was renamed shows its new name; its settings stay as saved.
    private static func withCurrentName(_ saved: Recipe) -> Recipe {
        guard let curated = CuratedLooks.recipes.first(where: { $0.id == saved.id }) else { return saved }
        return (try? Recipe(id: saved.id, name: curated.name, summary: curated.summary, adjustments: saved.adjustments)) ?? saved
    }

    static var defaultRecipe: Recipe {
        guard let first = CuratedLooks.recipes.first else {
            preconditionFailure("Emulsion ships curated looks")
        }
        return first
    }
}

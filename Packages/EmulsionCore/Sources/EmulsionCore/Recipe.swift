import Foundation

/// An artistic adjustment snapshot for one of the built-in render processes. A photo owns its grain
/// seed, its framing and its RAW white balance, which describes the light it was shot under.
public struct Recipe: Codable, Equatable, Identifiable, Sendable {
    /// The format written. Format 2 added the required `backing` (MOV-32); format 3 the required `stock`, `ratingStops`,
    /// `highlightEnergyStops` and `scanToning` (MOV-148); format 4 the required `lightLeak` and `lightLeakVariation`
    /// (MOV-150), so a format-3 reader rejects a leak it would otherwise drop; format 5 the required `colorMixer` (MOV-67);
    /// format 6 the required `printMaterial` (MOV-213) (docs/RECIPES.md).
    public static let formatVersion = 6
    /// Formats read: older formats print with the defaults of the settings they lack.
    static let readableFormatVersions: ClosedRange<Int> = 1...formatVersion
    public static let maximumFileSize = 65_536

    // Bounds combining-character sequences as well as visible character counts.
    private static let maximumNameLength = 80
    private static let maximumSummaryLength = 240
    private static let maximumMetadataSize = 4_096

    public let id: UUID
    public let name: String
    public let summary: String
    public let adjustments: Adjustments

    public init(id: UUID = UUID(), name: String, summary: String = "", adjustments: Adjustments) throws(EmulsionError) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var settings = adjustments
        settings.seed = 0
        settings.whiteBalance = nil
        settings.framing = Framing()
        guard !name.isEmpty, name.count <= Self.maximumNameLength, summary.count <= Self.maximumSummaryLength,
            name.utf8.count + summary.utf8.count <= Self.maximumMetadataSize,
            !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
            !summary.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
            // Also rejects NaN and ±infinity: clamping changes them (NaN never equals itself).
            settings.clamped() == settings
        else { throw .invalidRecipe }
        self.id = id
        self.name = name
        self.summary = summary
        self.adjustments = settings
    }

    public func applying(to current: Adjustments) -> Adjustments {
        var result = adjustments
        result.seed = current.seed
        result.whiteBalance = current.whiteBalance
        result.framing = current.framing
        return result
    }

    public func matches(_ current: Adjustments) -> Bool {
        applying(to: current) == current
    }

    public static func decode(_ data: Data) throws(EmulsionError) -> Recipe {
        guard data.count <= maximumFileSize else { throw .invalidRecipe }
        do { return try JSONDecoder().decode(Self.self, from: data) } catch let error as EmulsionError { throw error } catch {
            throw .invalidRecipe
        }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    private enum CodingKeys: String, CodingKey { case formatVersion, engineModel, id, name, summary, adjustments }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .formatVersion)
        guard Self.readableFormatVersions.contains(version) else { throw EmulsionError.recipeVersionUnsupported }
        guard let process = RenderProcess(engineModel: try container.decode(String.self, forKey: .engineModel)) else {
            throw EmulsionError.recipeModelUnsupported
        }
        let settings = try container.nestedContainer(keyedBy: Field.self, forKey: .adjustments)
        var adjustments = Adjustments()
        adjustments.process = process
        // A format reads the settings it has; keys of later formats there are unknown and ignored (docs/RECIPES.md).
        for field in Self.numericFields where version >= field.since {
            adjustments[keyPath: field.path] = try settings.decode(Double.self, forKey: field.key)
        }
        if version >= 2 { adjustments.backing = try settings.decode(AntihalationBacking.self, forKey: .backing) }
        if version >= 3 { adjustments.stock = try settings.decode(FilmStockChoice.self, forKey: .stock) }
        if version >= 4 {
            adjustments.lightLeakVariation = try settings.decode(Int.self, forKey: .lightLeakVariation)
        } else if version == 3, settings.contains(.lightLeak) || settings.contains(.lightLeakVariation) {
            // Format 3 as written before format 4 existed, unreleased (docs/RECIPES.md): both keys or neither.
            adjustments.lightLeak = try settings.decode(Double.self, forKey: .lightLeak)
            adjustments.lightLeakVariation = try settings.decode(Int.self, forKey: .lightLeakVariation)
        }
        if version >= 5 { adjustments.colorMixer = try settings.decode(ColorMixer.self, forKey: .colorMixer) }
        if version >= 6 { adjustments.printMaterial = try settings.decode(PrintMaterial.self, forKey: .printMaterial) }
        try self.init(
            id: container.decode(UUID.self, forKey: .id), name: container.decode(String.self, forKey: .name),
            summary: container.decode(String.self, forKey: .summary), adjustments: adjustments)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.formatVersion, forKey: .formatVersion)
        try container.encode(adjustments.process.engineModel, forKey: .engineModel)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(summary, forKey: .summary)
        var settings = container.nestedContainer(keyedBy: Field.self, forKey: .adjustments)
        for field in Self.numericFields { try settings.encode(adjustments[keyPath: field.path], forKey: field.key) }
        try settings.encode(adjustments.backing, forKey: .backing)
        try settings.encode(adjustments.stock, forKey: .stock)
        try settings.encode(adjustments.lightLeakVariation, forKey: .lightLeakVariation)
        try settings.encode(adjustments.colorMixer, forKey: .colorMixer)
        try settings.encode(adjustments.printMaterial, forKey: .printMaterial)
    }

    /// The keys of the `adjustments` object.
    private enum Field: String, CodingKey {
        case exposure, warmth, tint, color, highlights, shadows, grain, halation, backing
        case stock, ratingStops, highlightEnergyStops, scanToning, lightLeak, lightLeakVariation, colorMixer, printMaterial
    }

    /// The numeric adjustments and the format that added each; older formats read the default.
    private static var numericFields: [(key: Field, path: WritableKeyPath<Adjustments, Double>, since: Int)] {
        [
            (.exposure, \.exposure, 1), (.warmth, \.warmth, 1), (.tint, \.tint, 1), (.color, \.color, 1),
            (.highlights, \.highlights, 1), (.shadows, \.shadows, 1), (.grain, \.grain, 1), (.halation, \.halation, 1),
            (.ratingStops, \.ratingStops, 3), (.highlightEnergyStops, \.highlightEnergyStops, 3), (.scanToning, \.scanToning, 3),
            (.lightLeak, \.lightLeak, 4),
        ]
    }
}

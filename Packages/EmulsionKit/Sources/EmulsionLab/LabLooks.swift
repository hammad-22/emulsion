import EmulsionCore
import EmulsionKit
import Foundation

/// The looks the lab judges parameters on (MOV-179): three curated film looks, found by their fixed IDs, and one
/// lab-only provisional look that is never curated or saved.
public enum LabLooks {
    /// Everyday, Night Glow and Tungsten 800 in `CuratedLooks`.
    static let curatedIDs = [
        "00000000-0000-0000-0000-000000000001", "00000000-0000-0000-0000-000000000004",
        "00000000-0000-0000-0000-000000000006",
    ].compactMap(UUID.init(uuidString:))
    /// "LAB" in ASCII, so it never collides with a curated look's ID.
    static let provisionalID = UUID(uuidString: "4C414200-0000-0000-0000-000000000001")

    public static let recipes: [Recipe] =
        curatedIDs.compactMap { id in CuratedLooks.recipes.first { $0.id == id } } + [provisionalWarmPortrait].compactMap { $0 }

    public static func isProvisional(_ recipe: Recipe) -> Bool { recipe.id == provisionalID }

    @MainActor
    public static func offerProvisionalLooks(in store: RecipeStore) {
        if let look = provisionalWarmPortrait { store.offerBuiltIn(look, replacing: originalWarmPortrait) }
    }

    private static let provisionalWarmPortrait = originalWarmPortrait

    /// Keep the MOV-189 seed fixed when updating the current look so older installs can still identify it.
    /// Artistic starting values on the default daylight stock, to be checked against real film (MOV-184).
    static var originalWarmPortrait: Recipe? {
        guard let provisionalID else { return nil }
        var adjustments = Adjustments()
        adjustments.stock = .standard
        (adjustments.warmth, adjustments.color, adjustments.highlights, adjustments.shadows) = (0.12, -0.05, 0.2, 0.15)
        (adjustments.grain, adjustments.halation) = (0.25, 0.2)
        return try? Recipe(
            id: provisionalID, name: "Warm Portrait · provisional",
            summary: "Provisional: not yet checked against real film (MOV-184).", adjustments: adjustments)
    }
}

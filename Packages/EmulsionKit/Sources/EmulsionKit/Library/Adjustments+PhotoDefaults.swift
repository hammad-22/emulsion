import EmulsionCore
import Foundation

extension Adjustments {
    /// The seed comes from the photo's ID (23 bits), so re-renders and exports match and photos differ.
    static func defaults(for id: UUID, look: Adjustments = Adjustments()) -> Adjustments {
        var adjustments = look
        adjustments.seed = Double((Int(id.uuid.0) << 16 | Int(id.uuid.1) << 8 | Int(id.uuid.2)) % grainSeedCount)
        return adjustments
    }

    /// A look for a bundled sample shown outside the library (the empty library's prints), seeded from its file name
    /// so each sample shows its own grain.
    public static func sample(named name: String) -> Adjustments {
        var adjustments = Adjustments()
        adjustments.seed = grainSeed(forName: name)
        return adjustments
    }
}

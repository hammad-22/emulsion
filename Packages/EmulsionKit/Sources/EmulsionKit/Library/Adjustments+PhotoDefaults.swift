import EmulsionCore
import Foundation

extension Adjustments {
    /// The seed comes from the photo's ID (23 bits), so re-renders and exports match and photos differ.
    package static func defaults(for id: UUID, look: Adjustments = Adjustments()) -> Adjustments {
        var adjustments = look
        adjustments.seed = Double((Int(id.uuid.0) << 16 | Int(id.uuid.1) << 8 | Int(id.uuid.2)) % grainSeedCount)
        return adjustments
    }

    /// The default look with this edit's grain seed: what Reset returns to and what counts as unedited. A photo keeps
    /// the seed it was imported with; libraries saved before 23-bit seeds hold seeds below 1024.
    var defaultLookKeepingTheSeed: Adjustments {
        var rest = Adjustments()
        rest.seed = seed
        return rest
    }
}

import EmulsionCore
import Foundation

extension Adjustments {
    /// Seeds are whole numbers below 2^23: exact in the kernels' floats, and the digicam hash keeps neighbours apart there.
    static let grainSeedCount = 1 << 23

    /// The seed comes from the photo's ID (23 bits), so re-renders and exports match and photos differ.
    static func defaults(for id: UUID, look: Adjustments = Adjustments()) -> Adjustments {
        var adjustments = look
        adjustments.seed = Double((Int(id.uuid.0) << 16 | Int(id.uuid.1) << 8 | Int(id.uuid.2)) % grainSeedCount)
        return adjustments
    }

    /// A look for a bundled sample shown outside the library (the empty library's prints), seeded from its file name
    /// (FNV-1a) so each sample shows its own grain.
    public static func sample(named name: String, look: Adjustments = Adjustments()) -> Adjustments {
        var adjustments = look
        let hash = name.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        adjustments.seed = Double(Int(hash) % grainSeedCount)
        return adjustments
    }
}

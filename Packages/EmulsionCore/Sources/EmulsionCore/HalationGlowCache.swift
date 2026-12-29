import CoreImage
import CryptoKit
import Synchronization
import simd

/// One preview's rendered glow grid, reused while an edit changes nothing the glow reads (MOV-187; docs/ENGINE.md,
/// "Halation glow"). It belongs to its `Negative`, so it goes when the preview does.
final class HalationGlowCache: Sendable {
    /// Everything but the preview itself that the glow depends on.
    struct Key: Equatable {
        let edit: Adjustments
        /// All the glow reads of the film, which `edit` can't name when it is black and white.
        let sensitivity: simd_double3x3
        let tuning: HalationTuning
        /// The map's digest, not the map: a map can be 16 MB, and the cache lives as long as its preview.
        let highlightMap: SHA256Digest?
        let whiteBalanceTransform: WhiteBalanceTransform?
        let measuredMaxReturn: Double
    }

    private struct State {
        var key: Key?
        var glow: HalationGlow?
        var reuses = 0
    }

    private let state = Mutex(State())

    /// The glow for `key`: the kept one, else `make`'s. Its cells are rendered (`render`) and kept only when the same key comes
    /// twice in a row, so thumbnails and drags that change the glow at every step pay nothing for the cache.
    func glow(
        for key: Key, make: () throws -> HalationGlow, render: (CIImage) throws -> CIImage
    ) throws -> HalationGlow {
        let (isRepeated, kept) = state.withLock { state -> (Bool, HalationGlow?) in
            guard state.key == key else {
                state = State(key: key, glow: nil, reuses: state.reuses)
                return (false, nil)
            }
            if state.glow != nil { state.reuses += 1 }
            return (true, state.glow)
        }
        if let kept { return kept }
        guard isRepeated else { return try make() }
        var glow = try make()
        glow.cells = try render(glow.cells)
        state.withLock { [glow] in if $0.key == key { $0.glow = glow } }
        return glow
    }

    /// Renders that reused the kept glow; for tests.
    var reuseCount: Int { state.withLock { $0.reuses } }
    /// Whether a rendered glow is held; for tests.
    var holdsGlow: Bool { state.withLock { $0.glow != nil } }
}

extension Adjustments {
    /// This edit with every control the halation glow doesn't read at its default. A control added later counts as one
    /// it reads until it is listed here.
    var glowInputs: Adjustments {
        let defaults = Adjustments()
        var a = self
        a.exposure = defaults.exposure
        a.warmth = defaults.warmth
        a.tint = defaults.tint
        a.highlights = defaults.highlights
        a.shadows = defaults.shadows
        a.grain = defaults.grain
        a.halation = defaults.halation
        a.backing = defaults.backing
        a.seed = defaults.seed
        a.ratingStops = defaults.ratingStops
        a.scanToning = defaults.scanToning
        a.printMaterial = defaults.printMaterial
        a.framing = defaults.framing
        return a
    }
}

import CoreImage
import Synchronization

/// A full-size develop's clipped light, held for the photo being edited; see docs/ENGINE.md, "Night film".
///
/// `@unchecked Sendable`: the images are rendered buffers nothing mutates; the cache is a `Mutex`.
public final class ClippedLight: @unchecked Sendable {
    /// Longest edge kept, in pixels: a 2560 × 1920 half-float buffer is 39 MB.
    static let longEdge: CGFloat = 2560
    let image: CIImage
    /// Highlights per preview extent, made once and reused at other white balances; most recently used last.
    private let highlightsByExtent = Mutex<[(extent: CGRect, highlights: ClippedHighlights)]>([])
    /// Extents kept, each a preview-sized half-float buffer (about 24 MB at 2560 × 1440).
    static let keptExtents = 2

    init(image: CIImage) {
        self.image = image
    }

    /// The clipped highlights of a preview of `extent`, made by `make` once per extent.
    func highlights(for extent: CGRect, _ make: (CGRect) throws -> ClippedHighlights) throws -> ClippedHighlights {
        let kept = highlightsByExtent.withLock { kept -> ClippedHighlights? in
            guard let index = kept.firstIndex(where: { $0.extent == extent }) else { return nil }
            kept.append(kept.remove(at: index))
            return kept.last?.highlights
        }
        if let kept { return kept }
        let made = try make(extent)
        highlightsByExtent.withLock { kept in
            kept.append((extent, made))
            if kept.count > Self.keptExtents { kept.removeFirst(kept.count - Self.keptExtents) }
        }
        return made
    }

    /// The extents whose highlights are kept, least recently used first; for tests.
    var keptHighlightExtents: [CGRect] { highlightsByExtent.withLock { $0.map(\.extent) } }
}

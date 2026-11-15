import CoreImage
import Synchronization

/// The clipped light of a photo developed at full size (`Renderer.measureClippedLight`), kept small enough to hold for
/// the photo being edited and resized to each preview of it (`Renderer.preview`). Its energy is kept: a lamp smaller
/// than a preview pixel keeps its clipped-highlight estimate. Measured at one white balance; another changes which
/// light is clipped only slightly, so previews at other white balances reuse it as an approximation (export takes its
/// own). The surround brightness its previews read is taken from the first preview of each size and reused the same
/// way.
///
/// `@unchecked Sendable`: the images are rendered buffers that nothing mutates, and the cache of resized ones is a
/// `Mutex`.
public final class ClippedLight: @unchecked Sendable {
    /// The longest edge it is kept at: a 2560 × 1920 half-float buffer is 39 MB. Larger previews resize it up, smaller
    /// ones down, by the image's own Lanczos resampling.
    static let longEdge: CGFloat = 2560
    let image: CIImage
    /// Resized and rendered once per preview extent, with that preview's surround, so a new white balance of a preview
    /// (a step of a drag) renders neither again; the most recently used last.
    private let highlightsByExtent = Mutex<[(extent: CGRect, highlights: ClippedHighlights)]>([])
    /// Extents kept: the editor's preview and one more (a thumbnail, or the size before a window resize). Each is a
    /// preview-sized half-float buffer (about 24 MB at 2560 × 1440).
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

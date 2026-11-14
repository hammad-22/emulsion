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
    /// (a step of a drag) renders neither again.
    private let highlightsByExtent = Mutex<[CGRect: ClippedHighlights]>([:])

    init(image: CIImage) {
        self.image = image
    }

    /// The clipped highlights of a preview of `extent`, made by `make` once per extent.
    func highlights(for extent: CGRect, _ make: (CGRect) throws -> ClippedHighlights) throws -> ClippedHighlights {
        if let kept = highlightsByExtent.withLock({ $0[extent] }) { return kept }
        let made = try make(extent)
        highlightsByExtent.withLock { $0[extent] = made }
        return made
    }
}

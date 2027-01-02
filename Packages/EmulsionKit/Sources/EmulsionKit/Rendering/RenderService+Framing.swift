import CoreGraphics
import EmulsionCore
import Foundation
import ImageIO

extension RenderService {
    /// The long edge to develop the whole photo at, so its framed picture comes out `requested` long. `maxPreviewDimension`
    /// still caps the develop, so a tight crop fills a large screen with fewer pixels than the whole photo would.
    /// Rounded up as `ThumbnailCache.Key` rounds it, so every request that shares a thumbnail renders the same one.
    nonisolated func frameDimension(for requested: CGFloat, of url: URL, _ framing: Framing) -> CGFloat {
        guard framing.crop != nil || framing.straightenDegrees != 0, let size = photoSize(url) else { return requested }
        return Self.previewDimension(for: requested) * framing.enlargement(of: size)
    }

    /// The size the crop screen measures a crop on, read off the main actor.
    @concurrent public nonisolated func uprightSize(of url: URL) async -> CGSize? { photoSize(url) }

    /// The upright photo's size, from its file's header without decoding it; nil when it has none. The primary
    /// image is the one Core Image develops; in a HEIC it needn't be the first.
    private nonisolated func photoSize(_ url: URL) -> CGSize? {
        if let known = photoSizes.withLock({ $0[url] }) { return known }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = properties[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0
        else { return nil }
        // EXIF orientations 5…8 are the ones stored on their side.
        let isSideways = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let size = isSideways ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        photoSizes.withLock { $0[url] = size }
        return size
    }
}

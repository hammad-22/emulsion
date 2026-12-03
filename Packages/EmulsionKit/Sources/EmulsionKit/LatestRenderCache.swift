import CoreGraphics
import Foundation

/// Latest editor-sized render per photo, shown at once after a relayout. See Packages/EmulsionKit/NOTES.md, "LatestRenderCache".
/// `@unchecked Sendable` is safe: `NSCache` is thread-safe and `unpurged` is only touched under `lock`.
final class LatestRenderCache: @unchecked Sendable {
    /// The editor's photo plus the library preview.
    static let countLimit = 2
    private let images = NSCache<NSString, CGImage>()
    /// The tests' store: never purged, so caching is checkable (MOV-130).
    private var unpurged: [NSString: CGImage] = [:]
    private let lock = NSLock()
    private let purgesUnderMemoryPressure: Bool

    init(purgesUnderMemoryPressure: Bool = true) {
        self.purgesUnderMemoryPressure = purgesUnderMemoryPressure
        images.countLimit = Self.countLimit
    }

    /// Kept apart by whether the render used the photo's measured highlight map (MOV-158), so turning the setting
    /// off never shows a render made with it.
    func image(_ url: URL, measuredHighlights: Bool) -> CGImage? {
        let key = key(url, measuredHighlights: measuredHighlights)
        return purgesUnderMemoryPressure ? images.object(forKey: key) : lock.withLock { unpurged[key] }
    }

    func keep(_ image: CGImage, _ url: URL, maxDimension: CGFloat, measuredHighlights: Bool) {
        guard maxDimension > ThumbnailCache.maxDimension else { return }
        let key = key(url, measuredHighlights: measuredHighlights)
        if purgesUnderMemoryPressure {
            images.setObject(image, forKey: key)
        } else {
            lock.withLock { unpurged[key] = image }
        }
    }

    func remove(_ url: URL) {
        for measuredHighlights in [false, true] {
            let key = key(url, measuredHighlights: measuredHighlights)
            images.removeObject(forKey: key)
            lock.withLock { unpurged[key] = nil }
        }
    }

    private func key(_ url: URL, measuredHighlights: Bool) -> NSString {
        (measuredHighlights ? "measured:" + url.absoluteString : url.absoluteString) as NSString
    }
}

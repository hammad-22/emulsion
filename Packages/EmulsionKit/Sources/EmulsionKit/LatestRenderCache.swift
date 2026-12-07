import CoreGraphics
import EmulsionCore
import Foundation

/// Latest editor-sized render per photo, shown at once after a relayout. See Packages/EmulsionKit/NOTES.md, "LatestRenderCache".
/// `@unchecked Sendable` is safe: `NSCache` is thread-safe and `unpurged` and `tuned` are only touched under `lock`.
final class LatestRenderCache: @unchecked Sendable {
    /// The editor's photo plus the library preview.
    static let countLimit = 2
    private let images = NSCache<NSString, CGImage>()
    /// The tests' store: never purged, so caching is checkable (MOV-130).
    private var unpurged: [NSString: CGImage] = [:]
    /// The lab build's one tuned stand-in (MOV-179), replaced by each new tuned render; never an approved render's.
    private var tuned: (url: URL, tuning: LabTuning, image: CGImage)?
    private let lock = NSLock()
    private let purgesUnderMemoryPressure: Bool

    init(purgesUnderMemoryPressure: Bool = true) {
        self.purgesUnderMemoryPressure = purgesUnderMemoryPressure
        images.countLimit = Self.countLimit
    }

    func image(_ url: URL) -> CGImage? {
        purgesUnderMemoryPressure ? images.object(forKey: key(url)) : lock.withLock { unpurged[key(url)] }
    }

    /// The render of `url` with exactly `tuning`: an approved one as `image(_:)`, else the tuned stand-in if it matches.
    func image(_ url: URL, tuning: LabTuning) -> CGImage? {
        guard !tuning.isApproved else { return image(url) }
        return lock.withLock { tuned.flatMap { $0.url == url && $0.tuning == tuning ? $0.image : nil } }
    }

    func keep(_ image: CGImage, _ url: URL, maxDimension: CGFloat, tuning: LabTuning) {
        guard maxDimension > ThumbnailCache.maxDimension else { return }
        if !tuning.isApproved {
            lock.withLock { tuned = (url, tuning, image) }
        } else if purgesUnderMemoryPressure {
            images.setObject(image, forKey: key(url))
        } else {
            lock.withLock { unpurged[key(url)] = image }
        }
    }

    func remove(_ url: URL) {
        images.removeObject(forKey: key(url))
        lock.withLock {
            unpurged[key(url)] = nil
            if tuned?.url == url { tuned = nil }
        }
    }

    private func key(_ url: URL) -> NSString { url.absoluteString as NSString }
}

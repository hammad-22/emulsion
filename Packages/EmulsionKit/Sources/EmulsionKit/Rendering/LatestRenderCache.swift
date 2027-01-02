import CoreGraphics
import EmulsionCore
import Foundation

/// Latest editor-sized render per photo, shown at once after a relayout. See Packages/EmulsionKit/NOTES.md, "LatestRenderCache".
/// `@unchecked Sendable` is safe: `NSCache` is thread-safe and `unpurged` and `tuned` are only touched under `lock`.
final class LatestRenderCache: @unchecked Sendable {
    /// The editor's photo plus the library preview.
    static let countLimit = 2
    private let images = NSCache<NSString, Render>()
    /// The tests' store: never purged, so caching is checkable (MOV-130).
    private var unpurged: [NSString: Render] = [:]
    /// The lab build's one tuned stand-in (MOV-179), replaced by each new tuned render; never an approved render's.
    private var tuned: (url: URL, tuning: LabTuning, measuredHighlights: Bool, render: Render)?
    private let lock = NSLock()
    private let purgesUnderMemoryPressure: Bool

    /// A render and how it was framed: one framed differently has another shape, so it never stands in.
    private final class Render: Sendable {
        let image: CGImage
        let framing: Framing
        init(_ image: CGImage, _ framing: Framing) { (self.image, self.framing) = (image, framing) }
        func image(framedAs framing: Framing) -> CGImage? { self.framing == framing ? image : nil }
    }

    init(purgesUnderMemoryPressure: Bool = true) {
        self.purgesUnderMemoryPressure = purgesUnderMemoryPressure
        images.countLimit = Self.countLimit
    }

    /// Kept apart by whether the render used the photo's measured highlight map (MOV-158), so turning the setting
    /// off never shows a render made with it.
    func image(_ url: URL, framing: Framing, measuredHighlights: Bool) -> CGImage? {
        let key = key(url, measuredHighlights: measuredHighlights)
        let render = purgesUnderMemoryPressure ? images.object(forKey: key) : lock.withLock { unpurged[key] }
        return render?.image(framedAs: framing)
    }

    /// The render of `url` with exactly `tuning`: an approved one as `image(_:framing:measuredHighlights:)`, else the tuned
    /// stand-in if it matches.
    func image(_ url: URL, framing: Framing, measuredHighlights: Bool, tuning: LabTuning) -> CGImage? {
        guard !tuning.isApproved else { return image(url, framing: framing, measuredHighlights: measuredHighlights) }
        return lock.withLock {
            tuned.flatMap {
                $0.url == url && $0.tuning == tuning && $0.measuredHighlights == measuredHighlights
                    ? $0.render.image(framedAs: framing) : nil
            }
        }
    }

    func keep(_ image: CGImage, _ url: URL, framing: Framing, maxDimension: CGFloat, measuredHighlights: Bool, tuning: LabTuning) {
        guard maxDimension > ThumbnailCache.maxDimension else { return }
        let key = key(url, measuredHighlights: measuredHighlights)
        let render = Render(image, framing)
        if !tuning.isApproved {
            lock.withLock { tuned = (url, tuning, measuredHighlights, render) }
        } else if purgesUnderMemoryPressure {
            images.setObject(render, forKey: key)
        } else {
            lock.withLock { unpurged[key] = render }
        }
    }

    func remove(_ url: URL) {
        for measuredHighlights in [false, true] {
            let key = key(url, measuredHighlights: measuredHighlights)
            images.removeObject(forKey: key)
            lock.withLock { unpurged[key] = nil }
        }
        lock.withLock {
            if tuned?.url == url { tuned = nil }
        }
    }

    private func key(_ url: URL, measuredHighlights: Bool) -> NSString {
        (measuredHighlights ? "measured:" + url.absoluteString : url.absoluteString) as NSString
    }
}

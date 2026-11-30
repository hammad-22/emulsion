import CoreImage
import Synchronization

/// The renderer's caching context (MOV-147), used by one render at a time, each clearing the caches after itself.
/// Apple documents a `CIContext` as shareable across threads but says nothing about clearing its caches while another
/// thread renders through it. When parallel develops did that, a run could flip, and from then on develops differed
/// from the same develop made alone by up to 2^-7: 2 of 25 stress runs, 3 of 31 with an extra thread clearing caches
/// (`RAWDecoderConcurrencyTests`, MOV-166). The app already renders through it from one actor, so the lock never waits.
final class CachingContext: Sendable {
    private let context: CIContext
    private let lock = Mutex(())

    init(options: [CIContextOption: Any]) {
        context = CIContext(options: options)
    }

    /// Runs `body` alone on the context, then clears the caches. Everything one render reads from the cache
    /// (the exposure anchor's two thumbnails share one decode) goes in one call.
    func render<Result>(_ body: (CIContext) throws -> Result) rethrows -> Result {
        try lock.withLock { _ in
            defer { context.clearCaches() }
            return try body(context)
        }
    }
}

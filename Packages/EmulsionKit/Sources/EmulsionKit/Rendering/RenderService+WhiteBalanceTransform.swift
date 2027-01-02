import EmulsionCore
import Foundation

/// A RAW photo's as-shot white-balance sample, made once, and the transforms last used of those fitted from it (MOV-197).
struct WhiteBalanceFit {
    let asShot: WhiteBalanceSample
    /// Least recently used first; at most `RenderService.keptFitsPerPhoto`.
    private var entries: [(whiteBalance: CameraWhiteBalance, transform: WhiteBalanceTransform)] = []

    init(asShot: WhiteBalanceSample) { self.asShot = asShot }

    /// The transform last used, whatever its white balance.
    var latest: WhiteBalanceTransform? { entries.last?.transform }

    func holds(_ whiteBalance: CameraWhiteBalance) -> Bool { entries.contains { $0.whiteBalance == whiteBalance } }

    /// The transform kept for `whiteBalance`, now the last used.
    mutating func transform(for whiteBalance: CameraWhiteBalance) -> WhiteBalanceTransform? {
        guard let index = entries.firstIndex(where: { $0.whiteBalance == whiteBalance }) else { return nil }
        entries.append(entries.remove(at: index))
        return latest
    }

    mutating func keep(_ transform: WhiteBalanceTransform, for whiteBalance: CameraWhiteBalance) {
        entries.removeAll { $0.whiteBalance == whiteBalance }
        entries.append((whiteBalance, transform))
        if entries.count > RenderService.keptFitsPerPhoto { entries.removeFirst() }
    }
}

/// Carrying a stored highlight energy map, measured as shot, to the develop's white balance (MOV-158): the transform is
/// fitted once per photo and white balance from two small develops (`WhiteBalanceTransform`), on this actor, and the last
/// few used are kept. The open photo's white balance drag fits nothing per step: its renders use the transform last used
/// until the control rests (`clippedLightRemeasureDelay`), then one fit runs and the editor renders again.
extension RenderService {
    /// Photos whose fits are kept besides the open one: a fit holds a 256 px sample (about 0.6 MB).
    static let keptWhiteBalanceFits = 4
    /// White balances whose transforms are kept per photo, the last used (each small: a 3×3 and its fit's diagnostics).
    /// An engineering choice.
    static let keptFitsPerPhoto = 4

    /// `negative` with `map`, carried to `whiteBalance`; `pendingFit`, when a transform fitted at another white balance
    /// stood in (the open photo while `defersFit`), is the fit to await before rendering again. A develop as shot, a
    /// photo that isn't RAW or no map needs no transform.
    func attaching(
        _ map: HighlightEnergyMap?, to negative: Negative, of url: URL, whiteBalance: CameraWhiteBalance?, defersFit: Bool
    ) throws -> (negative: Negative, pendingFit: Task<Void, Never>?) {
        guard let map else { return (negative, nil) }
        guard negative.asShotWhiteBalance != nil, let whiteBalance else { return (negative.withHighlightEnergy(map), nil) }
        // A fit queued for another white balance stays queued: another view of the photo may be awaiting it.
        if let kept = whiteBalanceFits[url]?.transform(for: whiteBalance) {
            return (negative.withHighlightEnergy(map, whiteBalanceTransform: kept), nil)
        }
        if defersFit, let latest = whiteBalanceFits[url]?.latest, openPhoto.withLock({ $0 }) == url {
            return (negative.withHighlightEnergy(map, whiteBalanceTransform: latest), queueWhiteBalanceFit(url, whiteBalance))
        }
        let transform = try fitWhiteBalanceTransform(url, whiteBalance)
        return (negative.withHighlightEnergy(map, whiteBalanceTransform: transform), nil)
    }

    /// Fits and keeps `url`'s transform to `whiteBalance`: one small develop, two the first time (the as-shot sample is
    /// kept), from a decoder made for it and released after, so the open photo's kept decoder stays the only one.
    func fitWhiteBalanceTransform(_ url: URL, _ whiteBalance: CameraWhiteBalance) throws -> WhiteBalanceTransform {
        // Both develops share the decoder's anchor, which the transform doesn't depend on: a known one or none.
        guard
            let decoder = try engine().developer.rawDecoder(
                Self.contents(of: url), maxDimension: WhiteBalanceSample.longEdge, exposureAnchorStops: knownExposureAnchor(url) ?? 0)
        else { return .identity }
        var fit = try whiteBalanceFits[url] ?? WhiteBalanceFit(asShot: decoder.whiteBalanceSample(nil))
        let transform = try WhiteBalanceTransform(from: fit.asShot, to: decoder.whiteBalanceSample(whiteBalance))
        whiteBalanceFitCount += 1
        fit.keep(transform, for: whiteBalance)
        keep(fit, for: url)
        return transform
    }

    /// The open photo's fit to `whiteBalance`, after the control has rested; a newer one cancels it.
    private func queueWhiteBalanceFit(_ url: URL, _ whiteBalance: CameraWhiteBalance) -> Task<Void, Never> {
        if let queued = queuedWhiteBalanceFit, queued.url == url, queued.whiteBalance == whiteBalance { return queued.task }
        queuedWhiteBalanceFit?.task.cancel()
        let task = Task { [weak self] in
            if let gate = await self?.whiteBalanceFitGate {
                await gate()
            } else {
                try? await Task.sleep(for: Self.clippedLightRemeasureDelay)
            }
            await self?.fitQueued(url, whiteBalance)
        }
        queuedWhiteBalanceFit = (url, whiteBalance, task)
        return task
    }

    private func fitQueued(_ url: URL, _ whiteBalance: CameraWhiteBalance) {
        guard !Task.isCancelled, openPhoto.withLock({ $0 }) == url else { return }
        // An export may have fitted it while the control rested.
        if whiteBalanceFits[url]?.holds(whiteBalance) != true { _ = try? fitWhiteBalanceTransform(url, whiteBalance) }
        if queuedWhiteBalanceFit?.url == url, queuedWhiteBalanceFit?.whiteBalance == whiteBalance { queuedWhiteBalanceFit = nil }
    }

    private func keep(_ fit: WhiteBalanceFit, for url: URL) {
        whiteBalanceFits[url] = fit
        let open = openPhoto.withLock { $0 }
        for other in whiteBalanceFits.keys where whiteBalanceFits.count > Self.keptWhiteBalanceFits + 1 && other != url && other != open {
            whiteBalanceFits[other] = nil
        }
    }

    func forgetWhiteBalanceFits(_ url: URL) {
        whiteBalanceFits[url] = nil
        cancelQueuedWhiteBalanceFit(url)
    }

    /// Cleared as well as cancelled, so the next render at its white balance queues a new one.
    func cancelQueuedWhiteBalanceFit(_ url: URL) {
        if queuedWhiteBalanceFit?.url == url {
            queuedWhiteBalanceFit?.task.cancel()
            queuedWhiteBalanceFit = nil
        }
    }

    /// One task awaiting both, or whichever there is.
    static func both(_ first: Task<Void, Never>?, _ second: Task<Void, Never>?) -> Task<Void, Never>? {
        guard let first, let second else { return first ?? second }
        return Task {
            await first.value
            await second.value
        }
    }
}

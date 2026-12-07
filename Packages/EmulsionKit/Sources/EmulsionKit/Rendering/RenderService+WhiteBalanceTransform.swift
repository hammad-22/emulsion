import EmulsionCore
import Foundation

/// A RAW photo's as-shot white-balance sample, made once, and the transform last fitted from it, with its white balance.
struct WhiteBalanceFit {
    let asShot: WhiteBalanceSample
    var latest: (whiteBalance: CameraWhiteBalance, transform: WhiteBalanceTransform)?
}

/// Carrying a stored highlight energy map, measured as shot, to the develop's white balance (MOV-158): the transform is
/// fitted once per photo and white balance from two small develops (`WhiteBalanceTransform`), on this actor, and kept.
/// The open photo's white balance drag fits nothing per step: its renders use the transform last fitted until the
/// control rests (`clippedLightRemeasureDelay`), then one fit runs and the editor renders again.
extension RenderService {
    /// Photos whose fits are kept besides the open one: a fit holds a 256 px sample (about 0.6 MB).
    static let keptWhiteBalanceFits = 4

    /// `negative` with `map`, carried to `whiteBalance`; `pendingFit`, when a transform fitted at another white balance
    /// stood in (the open photo while `defersFit`), is the fit to await before rendering again. A develop as shot, a
    /// photo that isn't RAW or no map needs no transform.
    func attaching(
        _ map: HighlightEnergyMap?, to negative: Negative, of url: URL, whiteBalance: CameraWhiteBalance?, defersFit: Bool
    ) throws -> (negative: Negative, pendingFit: Task<Void, Never>?) {
        guard let map else { return (negative, nil) }
        guard negative.asShotWhiteBalance != nil, let whiteBalance else { return (negative.withHighlightEnergy(map), nil) }
        let latest = whiteBalanceFits[url]?.latest
        if let latest, latest.whiteBalance == whiteBalance {
            return (negative.withHighlightEnergy(map, whiteBalanceTransform: latest.transform), nil)
        }
        if defersFit, let latest, openPhoto.withLock({ $0 }) == url {
            return (negative.withHighlightEnergy(map, whiteBalanceTransform: latest.transform), queueWhiteBalanceFit(url, whiteBalance))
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
        let asShot = try whiteBalanceFits[url]?.asShot ?? decoder.whiteBalanceSample(nil)
        let transform = try WhiteBalanceTransform(from: asShot, to: decoder.whiteBalanceSample(whiteBalance))
        whiteBalanceFitCount += 1
        keep(WhiteBalanceFit(asShot: asShot, latest: (whiteBalance, transform)), for: url)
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
        _ = try? fitWhiteBalanceTransform(url, whiteBalance)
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

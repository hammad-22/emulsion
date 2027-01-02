import CoreGraphics
import EmulsionCore
import Foundation

/// A photo's stored highlight energy map file and, once read, the map (`.some(nil)`: unreadable, rendered without).
struct StoredHighlightMap: Sendable {
    let file: URL
    var map: HighlightEnergyMap?? = nil
}

/// Every photo's registered map file, and the maps read from them: the open photo's and the `kept` others read most
/// recently stay decoded; the rest are read again when a render needs them.
struct HighlightMaps: Sendable {
    private var stored: [URL: StoredHighlightMap] = [:]
    /// Photos with a decoded map, least recently read first.
    private var decoded: [URL] = []
    /// Maps being measured, by photo: renders made without one until it lands are refined once it does.
    var measurements: [URL: Task<Void, Never>] = [:]
    /// Map files read; for tests.
    var reads = 0

    subscript(url: URL) -> StoredHighlightMap? {
        get { stored[url] }
        set {
            stored[url] = newValue
            decoded.removeAll { $0 == url }
            if newValue == nil { measurements[url] = nil }
        }
    }

    /// Keeps `map`, read from `file`, unless the photo's file changed meanwhile; drops the least recently read decoded
    /// maps past `kept`, never `open`'s. An unreadable file's marker is kept: it is small.
    mutating func keep(_ map: HighlightEnergyMap?, from file: URL, for url: URL, open: URL?, kept: Int) {
        reads += 1
        guard stored[url]?.file == file else { return }
        stored[url]?.map = .some(map)
        guard map != nil else { return }
        decoded.removeAll { $0 == url }
        decoded.append(url)
        for evicted in decoded.filter({ $0 != open }).dropLast(kept) {
            decoded.removeAll { $0 == evicted }
            stored[evicted]?.map = nil
        }
    }

    /// Marks `url`'s decoded map read now.
    mutating func markRead(_ url: URL) {
        guard decoded.contains(url) else { return }
        decoded.removeAll { $0 == url }
        decoded.append(url)
    }

    /// Maps held decoded; for tests.
    var decodedCount: Int { decoded.count }
}

/// Measured clipped highlights (MOV-158): measuring on this actor, as the renderer's caching context requires
/// (MOV-147), and attaching stored maps to renders while `rendersMeasuredHighlights` is on.
extension RenderService {
    /// Decoded maps kept besides the open photo's: one can be about 16 MB (1024 × 768 cells of 4 floats and a ceiling
    /// plane), and a render that misses the thumbnail caches develops the original anyway, so reading its map file again
    /// costs little next to it.
    static let keptHighlightMaps = 2

    /// Renders, thumbnails and exports use photos' stored maps. Off by default; `AppSettings` sets it.
    public nonisolated var rendersMeasuredHighlights: Bool {
        get { measuredHighlightsSetting.withLock { $0 } }
        set { measuredHighlightsSetting.withLock { $0 = newValue } }
    }

    /// `url`'s map is stored in `file`; it is read when a render first needs it.
    nonisolated func useHighlightMap(_ file: URL, for url: URL) {
        highlightMaps.withLock { $0[url] = StoredHighlightMap(file: file) }
    }

    /// `url`'s map is being measured by `measurement`, which registers it (`useHighlightMap`) before it finishes.
    nonisolated func measuresHighlightMap(_ measurement: Task<Void, Never>, for url: URL) {
        highlightMaps.withLock { $0.measurements[url] = measurement }
    }

    nonisolated func endHighlightMapMeasurement(for url: URL) {
        highlightMaps.withLock { $0.measurements[url] = nil }
    }

    /// For a render of `url` made without a map while renders use maps: its measurement in flight, to await before
    /// rendering again.
    nonisolated func pendingHighlightMap(_ url: URL) -> Task<Void, Never>? {
        guard rendersMeasuredHighlights else { return nil }
        return highlightMaps.withLock { $0.measurements[url] }
    }

    /// Whether renders of `url` attach a map, without reading a file: a map not read yet counts as readable.
    nonisolated func usesMeasuredHighlights(_ url: URL) -> Bool {
        guard rendersMeasuredHighlights, let stored = highlightMaps.withLock({ $0[url] }) else { return false }
        return stored.map.map { $0 != nil } ?? true
    }

    /// `url`'s stored map, read when no decoded one is kept (`keptHighlightMaps`); nil without one or when it is unreadable.
    nonisolated func highlightMap(storedFor url: URL) -> HighlightEnergyMap? {
        let stored = highlightMaps.withLock { maps in
            maps.markRead(url)
            return maps[url]
        }
        guard let stored else { return nil }
        if let known = stored.map { return known }
        let map = (try? Data(contentsOf: stored.file)).flatMap { try? HighlightEnergyMap(encoded: $0) }
        let open = openPhoto.withLock { $0 }
        highlightMaps.withLock { $0.keep(map, from: stored.file, for: url, open: open, kept: Self.keptHighlightMaps) }
        return map
    }

    /// `url`'s stored highlight energy map, whatever `rendersMeasuredHighlights` says; for a debug screen
    /// (`HighlightEnergyMap.previewImage` draws it).
    @concurrent public nonisolated func highlightMap(_ url: URL) async -> HighlightEnergyMap? {
        highlightMap(storedFor: url)
    }

    /// The map of the RAW at `url` measured from `darkFrames` taken right after it.
    func measureHighlights(main url: URL, darkFrames: [DarkFrame]) throws -> HighlightMeasurement? {
        try engine().developer.measureHighlights(main: Self.contents(of: url), darkFrames: darkFrames)
    }

    /// The map of the still at `url` from its HDR gain map; nil without one.
    func measureHighlights(gainMapIn url: URL) throws -> HighlightMeasurement? {
        try engine().developer.measureHighlights(gainMapIn: Self.contents(of: url))
    }

    /// An editor-sized render with or without `url`'s stored map, whatever `rendersMeasuredHighlights` says, kept in
    /// no cache; for comparing the two on a debug screen. Without a stored map both are the plain render.
    public func image(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, usingMeasuredHighlights: Bool
    ) throws -> CGImage {
        let renderer = try engine()
        let preview = try negative(
            url, maxDimension: frameDimension(for: maxDimension, of: url, adjustments.framing),
            whiteBalance: adjustments.developWhiteBalance, clippedLight: nil, measured: false)
        let map = usingMeasuredHighlights ? highlightMap(storedFor: url) : nil
        let carried = try attaching(map, to: preview, of: url, whiteBalance: adjustments.developWhiteBalance, defersFit: false)
        return try renderer.cgImage(renderer.render(carried.negative, adjustments))
    }

    /// Where halation took the energy of `url`'s clipped highlights from under `adjustments`, with its stored map, at
    /// the editor's largest preview size, and how the map was carried to the white balance (form, residual, colour
    /// span); nil without a readable map or a clip level. For a debug screen.
    public func highlightEnergyReport(_ url: URL, _ adjustments: Adjustments) throws -> HighlightEnergyReport? {
        guard let map = highlightMap(storedFor: url) else { return nil }
        let preview = try negative(
            url, maxDimension: Self.maxPreviewDimension, whiteBalance: adjustments.developWhiteBalance, clippedLight: nil,
            measured: false)
        let carried = try attaching(map, to: preview, of: url, whiteBalance: adjustments.developWhiteBalance, defersFit: false)
        return try engine().highlightEnergyReport(for: carried.negative, adjustments: adjustments)
    }
}

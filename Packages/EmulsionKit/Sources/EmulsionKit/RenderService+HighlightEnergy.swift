import CoreGraphics
import EmulsionCore
import Foundation

/// A photo's stored highlight energy map file and, once read, the map (`.some(nil)`: unreadable, rendered without).
struct StoredHighlightMap: Sendable {
    let file: URL
    var map: HighlightEnergyMap?? = nil
}

/// Measured clipped highlights (MOV-158): measuring on this actor, as the renderer's caching context requires
/// (MOV-147), and attaching stored maps to renders while `rendersMeasuredHighlights` is on.
extension RenderService {
    /// Renders, thumbnails and exports use photos' stored maps. Off by default; `AppSettings` sets it.
    public nonisolated var rendersMeasuredHighlights: Bool {
        get { measuredHighlightsSetting.withLock { $0 } }
        set { measuredHighlightsSetting.withLock { $0 = newValue } }
    }

    /// `url`'s map is stored in `file`; it is read when a render first needs it.
    nonisolated func useHighlightMap(_ file: URL, for url: URL) {
        highlightMaps.withLock { $0[url] = StoredHighlightMap(file: file) }
    }

    /// Whether renders of `url` attach a map, without reading a file: a map not read yet counts as readable.
    nonisolated func usesMeasuredHighlights(_ url: URL) -> Bool {
        guard rendersMeasuredHighlights, let stored = highlightMaps.withLock({ $0[url] }) else { return false }
        return stored.map.map { $0 != nil } ?? true
    }

    /// `url`'s stored map, read once and kept (a few kB to about 1 MB); nil without one or when it is unreadable.
    nonisolated func highlightMap(storedFor url: URL) -> HighlightEnergyMap? {
        guard let stored = highlightMaps.withLock({ $0[url] }) else { return nil }
        if let known = stored.map { return known }
        let map = (try? Data(contentsOf: stored.file)).flatMap { try? HighlightEnergyMap(encoded: $0) }
        highlightMaps.withLock { maps in
            if maps[url]?.file == stored.file { maps[url]?.map = .some(map) }
        }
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
            url, maxDimension: maxDimension, whiteBalance: adjustments.developWhiteBalance, clippedLight: nil, measured: false)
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

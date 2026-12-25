import EmulsionCore
import Foundation

/// Highlight energy maps (MOV-158): measured in the background on the render service's actor from a capture's dark
/// frames or an import's gain map, stored as `<original>.highlights` beside the original, which is never changed.
/// See Packages/EmulsionKit/NOTES.md, "PhotoStore".
extension PhotoStore {
    /// The photo's stored map file, once measured; for a debug screen.
    public func highlightMapURL(for photo: PhotoRecord) -> URL? {
        photo.highlightMapFileName.map { folder.appending(path: $0) }
    }

    /// Registers each stored map with the render service. A map in an outdated format (MOV-158: version 1 stored stops
    /// over Apple's rebuilt clipped light) renders as no map: it is removed, a gain-map import is measured again when it
    /// is opened (`measureGainMapHighlightsIfNeeded`), and a capture, whose dark frames are gone, records why it has none.
    func restoreHighlightMaps() {
        var outdated = [UUID: URL]()
        for photo in photos {
            guard let map = highlightMapURL(for: photo) else { continue }
            if Self.isOutdated(map) {
                outdated[photo.id] = map
            } else {
                renderService.useHighlightMap(map, for: url(for: photo))
            }
        }
        guard !outdated.isEmpty else { return }
        do {
            try commit { photos in
                for i in photos.indices where outdated[photos[i].id] != nil {
                    photos[i].highlightMapFileName = nil
                    if photos[i].highlightMeasurement?.source == .darkFrame || photos[i].isRAW {
                        photos[i].highlightMeasurementFailure = Self.outdatedDarkFrameMap
                    }
                }
            }
        } catch {
            report(error)
            return
        }
        for file in outdated.values { try? FileManager.default.removeItem(at: file) }
    }

    /// Reads only the file's first bytes.
    private static func isOutdated(_ map: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: map) else { return false }
        defer { try? handle.close() }
        let start = (try? handle.read(upToCount: HighlightEnergyMap.fileStartBytes)) ?? Data()
        return HighlightEnergyMap.isOutdated(fileStart: start)
    }

    func measureHighlights(of photo: PhotoRecord, darkFrames: [DarkFrame]) {
        startMeasurement(of: photo, reportsNothingMeasured: true) { service, original in
            try await service.measureHighlights(main: original, darkFrames: darkFrames)
        }
    }

    /// Most stills have no gain map: the measurement then finds none and nothing is stored or reported. Imports are
    /// measured only while renders use maps: it is two full-size decodes on the render actor.
    func measureGainMapHighlights(of photo: PhotoRecord) {
        gainMapsLookedFor.insert(photo.id)
        startMeasurement(of: photo, reportsNothingMeasured: false) { service, original in
            try await service.measureHighlights(gainMapIn: original)
        }
    }

    /// A still imported while renders didn't use maps, opened now that they do: measured in the background, one at a
    /// time (opened during another measurement, it waits its turn) and once per launch. Renders made without its map are
    /// refined once it lands (`RenderService.pendingHighlightMap`).
    func measureGainMapHighlightsIfNeeded(of id: UUID) {
        guard renderService.rendersMeasuredHighlights, !gainMapsLookedFor.contains(id),
            let photo = photo(id), !photo.isRAW, photo.highlightMapFileName == nil
        else { return }
        guard highlightMeasurements.isEmpty else {
            if !queuedGainMapMeasurements.contains(id) { queuedGainMapMeasurements.append(id) }
            return
        }
        measureGainMapHighlights(of: photo)
    }

    /// Starts the first queued photo still needing a measurement, once none runs; skips those deleted or measured since,
    /// and drops the queue while renders don't use maps (each is measured on its next open once they do).
    private func measureNextQueuedGainMap() {
        while highlightMeasurements.isEmpty, !queuedGainMapMeasurements.isEmpty {
            measureGainMapHighlightsIfNeeded(of: queuedGainMapMeasurements.removeFirst())
        }
    }

    /// Cancels the photo's measurement and removes its map: the photo was deleted.
    func forgetHighlights(of photo: PhotoRecord) {
        highlightMeasurements.removeValue(forKey: photo.id)?.cancel()
        try? FileManager.default.removeItem(at: mapFile(for: photo))
    }

    /// The measurement in flight for a photo; for tests.
    func highlightMeasurement(of id: UUID) -> Task<Void, Never>? { highlightMeasurements[id] }

    private func mapFile(for photo: PhotoRecord) -> URL {
        folder.appending(path: StoredFileName.highlightMap(forOriginal: photo.fileName))
    }

    /// At `.utility`, so editor renders on the actor go first.
    private func startMeasurement(
        of photo: PhotoRecord, reportsNothingMeasured: Bool,
        _ measure: @escaping @Sendable (RenderService, URL) async throws -> HighlightMeasurement?
    ) {
        let (service, original, file) = (renderService, url(for: photo), mapFile(for: photo))
        let measurement = Task(priority: .utility) { [weak self] in
            if let gate = self?.highlightMeasurementGate { await gate() }
            let outcome: Result<HighlightMeasurement?, any Error>
            do {
                let measurement = try await measure(service, original)
                if let measurement { try await Self.write(measurement.map, to: file) }
                outcome = .success(measurement)
            } catch {
                outcome = .failure(error)
            }
            self?.keep(outcome, of: photo.id, file: file, reportsNothingMeasured: reportsNothingMeasured)
            service.endHighlightMapMeasurement(for: original)
        }
        highlightMeasurements[photo.id] = measurement
        service.measuresHighlightMap(measurement, for: original)
    }

    @concurrent private nonisolated static func write(_ map: HighlightEnergyMap, to file: URL) async throws {
        try map.encoded().write(to: file, options: .atomic)
    }

    private func keep(
        _ outcome: Result<HighlightMeasurement?, any Error>, of id: UUID, file: URL, reportsNothingMeasured: Bool
    ) {
        highlightMeasurements[id] = nil
        defer { measureNextQueuedGainMap() }
        guard let i = photos.firstIndex(where: { $0.id == id }) else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        do {
            switch outcome {
            case .success(let measurement?):
                try commit { photos in
                    photos[i].highlightMapFileName = file.lastPathComponent
                    photos[i].highlightMeasurement = measurement.report
                    photos[i].highlightMeasurementFailure = nil
                }
                renderService.useHighlightMap(file, for: url(for: photos[i]))
            case .success(nil):
                guard reportsNothingMeasured else { return }
                try commit { $0[i].highlightMeasurementFailure = Self.nothingMeasured }
            case .failure(let error):
                try commit { $0[i].highlightMeasurementFailure = String(describing: error) }
            }
        } catch {
            report(error)
        }
    }

    private static let nothingMeasured = "No measurement: the main frame isn't RAW, has no clip level, or no dark frame arrived."
    static let outdatedDarkFrameMap =
        "No measurement: the stored map was in an older format, and its dark frames are gone, so it can't be measured again."
}

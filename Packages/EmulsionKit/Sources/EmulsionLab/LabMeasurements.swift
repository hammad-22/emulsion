import CoreGraphics
import EmulsionCore
import EmulsionKit
import Foundation
import ImageIO
import Observation

/// The lab's live numbers (MOV-179): preview render times, the last export's time and memory, the thermal state and
/// the device. The screens render and export through `measurePreview` and `measureExport`, so timing happens only on
/// the lab's own calls, never on the main app's paths.
@MainActor @Observable
public final class LabMeasurements {
    /// The last export: wall time, footprint before and at its peak, the file and its pixels.
    public struct Export: Codable, Hashable, Sendable {
        public let durationMilliseconds: Double
        public let peakBytes: Int
        public let baselineBytes: Int
        public let outputBytes: Int
        public let pixelWidth: Int?
        public let pixelHeight: Int?
        public let format: Renderer.ExportFormat
    }

    /// Preview renders the rolling numbers cover.
    public static let previewWindow = 30

    /// The latest preview render times, oldest first, at most `previewWindow`.
    public private(set) var previewMilliseconds: [Double] = []
    public private(set) var lastExport: Export?
    /// Read each time it's shown: the system changes it on its own.
    public var thermalState: String { ProcessInfo.processInfo.thermalState.labName }
    public let deviceModel = DeviceModel.identifier
    public let log: LabMeasurementLog?

    public init(log: LabMeasurementLog? = nil) {
        self.log = log
    }

    public var lastPreviewMilliseconds: Double? { previewMilliseconds.last }
    public var meanPreviewMilliseconds: Double? {
        previewMilliseconds.isEmpty ? nil : previewMilliseconds.reduce(0, +) / Double(previewMilliseconds.count)
    }
    public var worstPreviewMilliseconds: Double? { previewMilliseconds.max() }

    /// The preview a lab screen shows for `render` (`RenderService.image(_:_:maxDimension:render:)`), timed, so a
    /// one-effect view times that view. A cancelled render isn't counted.
    public func measurePreview(
        _ service: RenderService, url: URL, adjustments: Adjustments, maxDimension: CGFloat, render: LabRender
    ) async throws -> CGImage {
        let start = ContinuousClock.now
        let image = try await service.image(url, adjustments, maxDimension: maxDimension, render: render)
        previewMilliseconds.append((ContinuousClock.now - start) / .milliseconds(1))
        if previewMilliseconds.count > Self.previewWindow {
            previewMilliseconds.removeFirst(previewMilliseconds.count - Self.previewWindow)
        }
        return image
    }

    /// Logs the rolling preview numbers as one entry; for the screen's Log button, not every render.
    public func logPreviews(edit: LabEdit, pixelWidth: Int? = nil, pixelHeight: Int? = nil) async throws {
        guard let log, let last = lastPreviewMilliseconds, let mean = meanPreviewMilliseconds, let worst = worstPreviewMilliseconds
        else { return }
        let values = [
            "lastMilliseconds": last, "meanMilliseconds": mean, "worstMilliseconds": worst, "renders": Double(previewMilliseconds.count),
        ]
        try await log.append(
            .init(
                kind: .preview, pixelWidth: pixelWidth, pixelHeight: pixelHeight, values: values, tuning: LabReadout.changedTuning(edit)))
    }

    /// A full-size export of `edit` through `service`, timed with its peak memory, and logged.
    public func measureExport(
        _ service: RenderService, url: URL, edit: LabEdit, format: Renderer.ExportFormat, comment: String? = nil
    ) async throws -> Data {
        let start = ContinuousClock.now
        let (data, peak, baseline) = try await MemoryProbe.peak {
            try await service.export(url, edit.adjustments, format: format, tuning: edit.tuning, comment: comment)
        }
        let size = Self.pixelSize(of: data)
        let export = Export(
            durationMilliseconds: (ContinuousClock.now - start) / .milliseconds(1), peakBytes: peak, baselineBytes: baseline,
            outputBytes: data.count, pixelWidth: size?.width, pixelHeight: size?.height, format: format)
        lastExport = export
        let values = [
            "durationMilliseconds": export.durationMilliseconds, "peakBytes": Double(peak), "baselineBytes": Double(baseline),
            "outputBytes": Double(data.count),
        ]
        try? await log?.append(
            .init(
                kind: .export, pixelWidth: size?.width, pixelHeight: size?.height, format: format.rawValue, values: values,
                tuning: LabReadout.changedTuning(edit)))
        return data
    }

    private static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }
}

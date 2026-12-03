import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit
@testable import EmulsionLab

struct MemoryProbeTests {
    @Test func theFootprintIsPlausible() {
        let bytes = MemoryProbe.footprintBytes()
        #expect(bytes > 1 << 20 && bytes < 64 << 30)
    }

    @Test func thePeakCoversAnAllocation() async {
        let (count, peak, baseline) = await MemoryProbe.peak(interval: .milliseconds(5)) { () async -> Int in
            let bytes = [UInt8](repeating: 1, count: 64 << 20)
            try? await Task.sleep(for: .milliseconds(60))
            return bytes.reduce(0) { $0 + Int($1) }
        }
        #expect(count == 64 << 20)
        #expect(baseline > 0 && peak >= baseline)
        #expect(peak - baseline >= 32 << 20, "peak \(peak), baseline \(baseline)")
    }
}

@MainActor struct LabMeasurementLogTests {
    @Test func entriesAppendAndReadBack() async throws {
        let library = TestLibrary()
        try FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        let log = LabMeasurementLog(folder: library.folder)
        try await log.append(.init(kind: .export, pixelWidth: 640, pixelHeight: 480, format: "jpeg", values: ["peakBytes": 5], tuning: []))
        try await log.append(.init(kind: .preview, values: ["meanMilliseconds": 12.5], tuning: ["grain.cellScale=1.50×"]))

        let entries = await log.entries()
        #expect(entries.map(\.kind) == [.export, .preview])
        #expect(entries[0].pixelWidth == 640 && entries[1].values["meanMilliseconds"] == 12.5)
        #expect(entries[1].deviceModel == DeviceModel.identifier && !entries[1].osVersion.isEmpty)
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2)
        #expect(!text.contains(library.folder.path(percentEncoded: false)), "no paths")

        try await log.clear()
        #expect(await log.entries().isEmpty)
    }

    @Test func theLogDropsItsOldestLines() async throws {
        let library = TestLibrary()
        try FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        let log = LabMeasurementLog(folder: library.folder, maximumLines: 5)
        for i in 0..<12 { try await log.append(.init(kind: .export, values: ["index": Double(i)], tuning: [])) }

        // Past 5 lines a trim keeps the newest 80%, 4 lines: after appends 6, 8, 10 and 12.
        #expect(await log.entries().map { $0.values["index"] } == [8, 9, 10, 11])
        let reopened = LabMeasurementLog(folder: library.folder, maximumLines: 5)
        try await reopened.append(.init(kind: .export, values: ["index": 12], tuning: []))
        #expect(await reopened.entries().map { $0.values["index"] } == [8, 9, 10, 11, 12])
        try await reopened.append(.init(kind: .export, values: ["index": 13], tuning: []))
        #expect(await reopened.entries().map { $0.values["index"] } == [10, 11, 12, 13])
    }

    @Test func measurementsTimePreviewsAndExports() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.detailedJPEG, fileExtension: "jpg"))
        let log = LabMeasurementLog(folder: library.folder)
        let measurements = LabMeasurements(log: log)
        for grain in [0.1, 0.2, 0.3] {
            var edit = LabEdit()
            edit.adjustments.grain = grain
            _ = try await measurements.measurePreview(
                library.renderService, url: url, adjustments: edit.adjustments, maxDimension: 600, render: LabRender(tuning: edit.tuning))
        }
        #expect(measurements.previewMilliseconds.count == 3)
        _ = try await measurements.measurePreview(
            library.renderService, url: url, adjustments: .init(), maxDimension: 600, render: LabRender(view: .grainOnly))
        #expect(measurements.previewMilliseconds.count == 4, "a one-effect view is timed too")
        #expect(try #require(measurements.worstPreviewMilliseconds) >= #require(measurements.meanPreviewMilliseconds))

        let data = try await measurements.measureExport(library.renderService, url: url, edit: LabFixtures.tunedEdit, format: .jpeg)
        let export = try #require(measurements.lastExport)
        #expect(export.outputBytes == data.count && export.pixelWidth == TestPhoto.detailedSize.width)
        #expect(export.peakBytes >= export.baselineBytes && export.durationMilliseconds > 0)
        try await measurements.logPreviews(edit: LabEdit())
        let entries = await log.entries()
        #expect(entries.map(\.kind) == [.export, .preview])
        #expect(entries[0].tuning == LabReadout.changedTuning(LabFixtures.tunedEdit))
        #expect(entries[1].values["renders"] == 4)
    }
}

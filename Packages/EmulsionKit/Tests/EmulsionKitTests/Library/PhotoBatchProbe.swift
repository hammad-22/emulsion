import CoreImage
import Foundation
import ImageIO
import Testing

@testable import EmulsionKit

/// EMULSION_PERF=1. Compare the peak with the footprint at each completed file, on the same hardware.
@MainActor
struct PhotoBatchProbe {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["EMULSION_PERF"] != nil))
    func shareTwenty48MegapixelPhotos() async throws {
        let library = TestLibrary()
        library.settings.format = .jpeg
        let width = 8000
        let height = 6000
        let gray = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try #require(
            CIContext(options: [.useSoftwareRenderer: true])
                .jpegRepresentation(of: gray, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
        for _ in 0..<20 { _ = try await library.store.add(bytes, fileExtension: "jpg") }
        let ids = Set(library.store.photos.map(\.id))
        let measurement = await MemoryProbe.peak {
            await PhotoBatch.share.run(on: ids, in: library.store, settings: library.settings) { count in
                print("After \(count) exports, footprint \(MemoryProbe.footprintBytes()) bytes")
            }
        }
        print("Baseline \(measurement.baselineBytes) bytes, peak \(measurement.peakBytes) bytes")
        #expect(measurement.result.files.count == 20)
        for file in measurement.result.files {
            let properties = try TestPhoto.properties(of: Data(contentsOf: file))
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == width)
            #expect(properties[kCGImagePropertyPixelHeight] as? Int == height)
        }
    }
}

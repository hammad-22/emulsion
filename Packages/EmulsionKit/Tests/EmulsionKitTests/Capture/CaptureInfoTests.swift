import Foundation
import ImageIO
import Testing

@testable import EmulsionKit

struct CaptureInfoTests {
    private static let english = Locale(identifier: "en_US")

    private static func info(
        format: RAWFormat = .bayer, size: (width: Int, height: Int)? = (4032, 3024),
        exposure: ExposureMetadata = ExposureMetadata(exposureSeconds: 1.0 / 120, iso: 80, aperture: 1.78, focalLengthMillimetres: 6.86),
        flashMode: CameraFlashMode = .off, flashFired: Bool = false
    ) -> CaptureInfo {
        CaptureInfo(
            format: format, requestedResolution: .standard, flashMode: flashMode, flashFired: flashFired, rawPixelSize: size, lens: .wide,
            exposure: exposure,
            capturedAt: Date(timeIntervalSinceReferenceDate: 800_000_000), deviceModel: "iPhone18,2")
    }

    @Test func roundTripsThroughJSON() throws {
        var info = Self.info()
        info.pair = CaptureInfo.Pair(id: UUID(), index: 1, count: 2, gapSeconds: 0.42)

        let decoded = try JSONDecoder().decode(CaptureInfo.self, from: JSONEncoder().encode(info))

        #expect(decoded == info)
        let fired = Self.info(flashMode: .auto, flashFired: true)
        #expect(try JSONDecoder().decode(CaptureInfo.self, from: JSONEncoder().encode(fired)).flashFired == true)
    }

    @Test func decodesWithoutItsOptionalFields() throws {
        let json = #"{"format":"proRAW","requestedResolution":"full","lens":"telephoto","deviceModel":"iPhone18,2","capturedAt":0}"#

        let decoded = try JSONDecoder().decode(CaptureInfo.self, from: Data(json.utf8))

        #expect(decoded.format == .proRAW)
        #expect(decoded.requestedResolution == .full)
        #expect(decoded.lens == .telephoto)
        #expect(decoded.rawPixelWidth == nil && decoded.iso == nil && decoded.pair == nil && decoded.megapixels == nil)
        #expect(decoded.flashMode == nil)
        #expect(decoded.flashFired == nil)
    }

    @Test func summaryReadsLikeACameraReadout() {
        #expect(Self.info().summary(locale: Self.english) == "RAW · 12 MP · 1/120 s · ISO 80 · ƒ/1.8")
        let long = Self.info(
            format: .proRAW, size: (8064, 6048), exposure: ExposureMetadata(exposureSeconds: 1.5, iso: 1250, aperture: 2.8))
        #expect(long.summary(locale: Self.english) == "ProRAW · 48 MP · 1.5 s · ISO 1250 · ƒ/2.8")
    }

    @Test func summaryLeavesOutWhatTheCameraDidNotReport() {
        #expect(Self.info(size: nil, exposure: ExposureMetadata()).summary(locale: Self.english) == "RAW")
    }

    @Test func megapixelsComeFromTheDeliveredSize() {
        #expect(Self.info().megapixels == 12.192768, "4032 × 3024")
    }

    @Test func exposureIsReadFromExif() {
        let metadata: [String: Any] = [
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifExposureTime as String: 0.004,
                kCGImagePropertyExifISOSpeedRatings as String: [64],
                kCGImagePropertyExifFNumber as String: 1.78,
                kCGImagePropertyExifFocalLength as String: 6.765,
            ]
        ]

        #expect(
            ExposureMetadata(metadata: metadata)
                == ExposureMetadata(exposureSeconds: 0.004, iso: 64, aperture: 1.78, focalLengthMillimetres: 6.765))
        #expect(ExposureMetadata(metadata: [:]) == ExposureMetadata())
    }

    @Test func deviceModelIsTheHardwareIdentifier() {
        #expect(!DeviceModel.identifier.isEmpty)
        #expect(DeviceModel.identifier.contains(","), "such as iPhone18,2 or Mac15,6")
    }

    /// A zero-shutter-lag frame may carry a timestamp from before the pair's first frame: its gap is unknown, not negative.
    @Test func aPairGapIsPositiveOrUnknown() {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let first = CapturedPhoto.Moment(timestampSeconds: 10, capturedAt: date)
        func gap(_ timestamp: Double?, _ capturedAt: Date = date) -> Double? {
            CapturedPhoto.Moment(timestampSeconds: timestamp, capturedAt: capturedAt).pairGap(since: first)
        }
        #expect(gap(10.25) == 0.25)
        #expect(gap(9.9) == nil && gap(10) == nil && gap(.infinity) == nil && gap(.nan) == nil)
        #expect(gap(nil, date.addingTimeInterval(0.5)) == 0.5, "by the delivery dates without the camera's clock")
        #expect(gap(nil, date.addingTimeInterval(-0.5)) == nil)
    }
}

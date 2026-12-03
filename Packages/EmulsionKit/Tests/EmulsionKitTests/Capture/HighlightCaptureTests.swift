import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct HighlightCaptureTests {
    @Test func theMainShotIsAskedForIdenticallyWithTheBracketOnAndOff() async throws {
        var requests: [[PhotoRequest]] = []
        for bracket in [HighlightBracket.off, .twoFrames, HighlightBracket(mode: .singleShots, darkFrameStops: [8])] {
            let library = TestLibrary()
            let source = MockCameraSource()
            library.settings.resolution = .full
            _ = try await library.captureWithDarkFrames(bracket, source: source)
            requests.append(await source.mainRequests)
        }

        #expect(requests.count == 3 && requests.allSatisfy { $0 == requests[0] && $0.count == 1 })
    }

    @Test func withTheBracketOffNoDarkFrameIsTakenOrReported() async throws {
        let library = TestLibrary()
        let source = MockCameraSource(canned: HighlightCaptures.nightLamps)

        let photo = try await library.captureWithDarkFrames(.off, source: source)

        #expect(await source.darkFrameRequests.isEmpty)
        #expect(photo.highlightCapture == nil && photo.highlightMapFileName == nil && photo.highlightMeasurementFailure == nil)
    }

    @Test func darkFramesAreDeliveredAndReported() async throws {
        let source = MockCameraSource(canned: HighlightCaptures.nightLamps)
        _ = try await source.start(lens: .wide)

        let photo = try await source.capture(.standard, flashMode: .off, highlightBracket: .twoFrames)

        let report = try #require(photo.highlightReport)
        #expect(photo.darkFrames.count == 2 && photo.exposure != nil)
        #expect(report.modeUsed == .bracket && report.issue == nil && report.requested == .twoFrames)
        #expect(report.frames.map(\.requestedStops) == [5, 10])
        for frame in report.frames {
            #expect(abs((frame.exifStops ?? 0) - frame.plannedStops) < 1e-9, "Exif agrees with the plan")
            #expect((frame.millisecondsAfterMain ?? 0) > 0)
        }
        #expect(photo.measurableDarkFrames.map(\.exposureStops).map { $0.rounded() } == [5, 10])
    }

    @Test func aDarkFrameFailureStillKeepsThePhoto() async throws {
        let library = TestLibrary()
        let source = MockCameraSource(canned: HighlightCaptures.nightLamps, darkFramesFail: true)

        let photo = try await library.captureWithDarkFrames(.twoFrames, source: source)

        #expect(FileManager.default.fileExists(atPath: library.store.url(for: photo).path(percentEncoded: false)))
        #expect(photo.highlightCapture?.issue == .captureFailed && photo.highlightCapture?.modeUsed == .off)
        #expect(photo.highlightMapFileName == nil)
    }

    @Test func capabilitiesExplainWhyDarkFramesCantBeTaken() {
        let capabilities = DarkFrameCapabilities(
            bayerRAWAvailable: true, maxBracketedPhotoCount: 1, supportsCustomExposure: false, minExposureSeconds: 1e-5,
            minISO: 50, exposureSeconds: 0.01, iso: 100, lensAperture: 1.78, zoomFactor: 1)

        #expect(capabilities.issue(for: .oneFrame) == nil)
        #expect(capabilities.issue(for: .twoFrames) == .bracketTruncated)
        #expect(capabilities.issue(for: HighlightBracket(mode: .singleShots, darkFrameStops: [8])) == .customExposureUnsupported)
        #expect(capabilities.issue(for: .off) == nil)
    }
}

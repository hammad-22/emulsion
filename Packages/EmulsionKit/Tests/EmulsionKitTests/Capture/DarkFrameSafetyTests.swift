import Foundation
import Testing

@testable import EmulsionKit

/// Dark frames never cost the main photo or the viewfinder's exposure (MOV-158).
struct DarkFrameSafetyTests {
    private static let previous = DarkFramePlan.Exposure(seconds: 1.0 / 60, iso: 400)

    /// Tap-to-meter leaves `.autoExpose` → `.locked`; re-setting `.locked` would lock at the dark frame's exposure.
    @Test func aLockedOrCustomExposureComesBackAtItsOwnValues() {
        func action(_ mode: ExposureRestore.Mode) -> ExposureRestore.Action {
            ExposureRestore(mode: mode, exposure: Self.previous, targetBias: -0.5).action
        }
        #expect(action(.locked) == .custom(Self.previous, thenLock: true))
        #expect(action(.custom) == .custom(Self.previous, thenLock: false))
        #expect(action(.autoExpose) == .automatic(.autoExpose))
        #expect(action(.continuousAutoExposure) == .automatic(.continuousAutoExposure))
    }

    @Test func darkFramesThatNeverFinishStillReturnTheMainPhoto() async throws {
        let source = MockCameraSource(canned: HighlightCaptures.nightLamps, darkFramesHang: true, darkFrameTimeout: .milliseconds(200))
        _ = try await source.start(lens: .wide)
        let start = ContinuousClock.now

        let photo = try await source.capture(.standard, highlightBracket: .twoFrames)

        // The hang lasts an hour; any bound far below it proves the deadline fired. A tight bound failed on a loaded CI
        // runner (3.5 s: the main capture and the mock's develop, not the wait).
        #expect(start.duration(to: .now) < .seconds(60))
        #expect(photo.data == HighlightCaptures.nightLamps.main)
        #expect(photo.darkFrames.isEmpty)
        #expect(photo.highlightReport?.issue == .darkFramesTimedOut && photo.highlightReport?.modeUsed == .off)
    }

    @Test func workWithinTheDeadlineReturnsItsResult() async {
        #expect(await DarkFrameDeadline.result(within: .seconds(5)) { 7 } == 7)
    }

    /// The work ignores cancellation and finishes after the deadline: its late result resumes nothing.
    @Test func aLateResultAfterTheDeadlineIsDropped() async throws {
        let result = await DarkFrameDeadline.result(within: .milliseconds(50)) {
            await Task { try? await Task.sleep(for: .milliseconds(200)) }.value
            return 7
        }
        #expect(result == nil)
        try await Task.sleep(for: .milliseconds(300))
    }
}

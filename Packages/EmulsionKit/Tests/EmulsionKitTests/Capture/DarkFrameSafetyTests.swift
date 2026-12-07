import Foundation
import Synchronization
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

    /// The dark frames' capture never completes (the mock hangs) and the deadline is injected: getting the main photo
    /// back with `.darkFramesTimedOut` is the proof that the deadline fired; no elapsed time is measured.
    @Test func darkFramesThatNeverFinishStillReturnTheMainPhoto() async throws {
        let source = MockCameraSource(canned: HighlightCaptures.nightLamps, darkFramesHang: true, darkFrameTimeout: .milliseconds(200))
        _ = try await source.start(lens: .wide)

        let photo = try await source.capture(.standard, format: .proRAW, flashMode: .off, highlightBracket: .twoFrames)

        #expect(photo.data == HighlightCaptures.nightLamps.main)
        #expect(photo.darkFrames.isEmpty)
        #expect(photo.highlightReport?.issue == .darkFramesTimedOut && photo.highlightReport?.modeUsed == .off)
    }

    /// The user's manual exposure (MOV-182) is what comes back after single dark shots, not automatic exposure; with
    /// automatic exposure it stays automatic. On a device `exposureToRestore` reads the custom mode and its values.
    @Test(arguments: [true, false])
    func singleDarkShotsKeepTheChosenExposure(manual: Bool) async throws {
        let source = MockCameraSource(canned: HighlightCaptures.nightLamps)
        let start = try await source.start(lens: .wide)
        let chosen: CameraCapabilities = manual ? try await source.changeExposure(.shutter(seconds: 1.0 / 125)) : start
        let before = try #require(chosen.exposure)

        let photo = try await source.capture(.standard, format: .proRAW, flashMode: .off, highlightBracket: Self.singleShots)

        let restarted = try await source.start(lens: .wide)
        let after = try #require(restarted.exposure)
        #expect(photo.darkFrames.count == 2)
        #expect(after.isManual == manual)
        #expect(after.shutterSeconds == before.shutterSeconds)
        #expect(after.iso == before.iso)
        let mode: ExposureRestore.Mode = manual ? .custom : .continuousAutoExposure
        let expected: ExposureRestore.Action =
            manual ? .custom(Self.previous, thenLock: false) : .automatic(.continuousAutoExposure)
        #expect(ExposureRestore(mode: mode, exposure: Self.previous, targetBias: 0).action == expected)
    }

    /// The flash lights only the main frame, so dark frames would not measure the same light.
    @Test func noDarkFramesWithTheFlash() async throws {
        let source = MockCameraSource(canned: HighlightCaptures.nightLamps)
        _ = try await source.start(lens: .wide)

        let photo = try await source.capture(.standard, format: .proRAW, flashMode: .on, highlightBracket: .twoFrames)

        #expect(photo.data == HighlightCaptures.nightLamps.main)
        #expect(photo.darkFrames.isEmpty)
        #expect(photo.highlightReport?.issue == .flashUsed)
    }

    private static let singleShots = HighlightBracket(mode: .singleShots, darkFrameStops: [5, 10])

    /// Flash on auto that doesn't fire leaves the dark frames to be taken: the decision is the delivered photo's.
    @Test func flashOnAutoThatDoesNotFireKeepsTheDarkFrames() async throws {
        let source = MockCameraSource(canned: HighlightCaptures.nightLamps)
        _ = try await source.start(lens: .wide)

        let photo = try await source.capture(.standard, format: .proRAW, flashMode: .auto, highlightBracket: .twoFrames)

        #expect(photo.darkFrames.count == 2)
        #expect(photo.highlightReport?.issue == nil)
    }

    /// When the deadline wins, the work is cancelled before the caller goes on (to restore the exposure, on a device), so
    /// it can never act after that: at the moment the caller is resumed, the work's cancellation handler has run.
    @Test func theWorkIsCancelledBeforeTheCallerResumes() async {
        let cancelled = Mutex(false)
        let cancelledAtResume = Mutex<Bool?>(nil)
        let work: @Sendable () async -> Int = {
            await withTaskCancellationHandler {
                try? await Task.sleep(for: .seconds(3600))
                return 7
            } onCancel: {
                cancelled.withLock { $0 = true }
            }
        }
        let result = await DarkFrameDeadline.result(
            within: .milliseconds(20), beforeResumingAfterDeadline: { cancelledAtResume.withLock { $0 = cancelled.withLock { $0 } } },
            of: work)
        #expect(result == nil)
        #expect(cancelledAtResume.withLock { $0 } == true)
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

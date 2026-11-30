import Foundation
import Testing

@testable import EmulsionKit

struct DarkFramePlanTests {
    private static let limits = DarkFramePlan.Limits(minSeconds: 1.0 / 32_000, maxSeconds: 1, minISO: 50, maxISO: 6400)

    @Test func stopsWithinTheShortestDurationOnlyShortenIt() throws {
        let plan = DarkFramePlan(current: .init(seconds: 1.0 / 60, iso: 400), limits: Self.limits, requestedStops: [8])
        let frame = try #require(plan.frames.first)

        #expect(abs(frame.exposure.seconds - 1.0 / 60 / 256) < 1e-12)
        #expect(frame.exposure.iso == 400)
        #expect(abs(frame.plannedStops - 8) < 1e-9 && frame.requestedStops == 8)
    }

    @Test func pastTheShortestDurationTheISOGoesDown() throws {
        // 1/60 s → 1/32000 s is log2(533.3) = 9.06 stops; the last 0.94 come from ISO 400 → 209.
        let plan = DarkFramePlan(current: .init(seconds: 1.0 / 60, iso: 400), limits: Self.limits, requestedStops: [10])
        let frame = try #require(plan.frames.first)

        #expect(frame.exposure.seconds == Self.limits.minSeconds)
        #expect(abs(frame.exposure.iso - 400 * (32_000.0 / 60) / 1024) < 1e-9)
        #expect(abs(frame.plannedStops - 10) < 1e-9)
    }

    @Test func unreachableStopsAreClampedAndRecorded() throws {
        // At most log2(32000/60) + log2(400/50) = 9.06 + 3 = 12.06 stops darker.
        let plan = DarkFramePlan(current: .init(seconds: 1.0 / 60, iso: 400), limits: Self.limits, requestedStops: [14])
        let frame = try #require(plan.frames.first)

        #expect(frame.requestedStops == 14)
        #expect(frame.exposure == .init(seconds: Self.limits.minSeconds, iso: Self.limits.minISO))
        #expect(abs(frame.plannedStops - log2(32_000.0 / 60 * 8)) < 1e-9)
    }

    @Test func framesAreOrderedLighterToDarker() {
        let plan = DarkFramePlan(current: .init(seconds: 1.0 / 30, iso: 800), limits: Self.limits, requestedStops: [10, 5, -1, .nan])

        #expect(plan.frames.map(\.requestedStops) == [5, 10])
        #expect(plan.frames[0].exposure.seconds > plan.frames[1].exposure.seconds)
    }

    @Test func aBracketAsksForItsStopsLighterFirstAndNoneWhenOff() {
        #expect(HighlightBracket(mode: .bracket, darkFrameStops: [10, 5]).requestedStops == [5, 10])
        #expect(!HighlightBracket(mode: .off, darkFrameStops: [8]).isOn)
        #expect(!HighlightBracket.off.isOn && HighlightBracket.twoFrames.isOn)
    }
}

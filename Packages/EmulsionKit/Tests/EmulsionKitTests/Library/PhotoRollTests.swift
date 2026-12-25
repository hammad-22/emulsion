import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

struct PhotoRollTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func photo(at seconds: TimeInterval, _ look: Adjustments = Adjustments()) -> PhotoRecord {
        let id = UUID()
        return PhotoRecord(
            id: id, created: Self.start + seconds, fileName: "\(id.uuidString).jpg", isRAW: false,
            adjustments: .defaults(for: id, look: look))
    }

    private func look(_ name: String) throws -> Recipe {
        try #require(CuratedLooks.recipes.first { $0.name == name })
    }

    @Test func anEmptyLibraryHasNoRolls() {
        #expect(PhotoRoll.rolls(of: []).isEmpty)
    }

    @Test func framesRunInOrderAndCountFromOne() throws {
        let photos = [photo(at: 0), photo(at: 60), photo(at: 120)]
        let rolls = PhotoRoll.rolls(of: photos.reversed())
        let roll = try #require(rolls.first)
        #expect(rolls.count == 1)
        #expect(roll.frames.map(\.photo) == photos)
        #expect(roll.frames.map(\.number) == [1, 2, 3])
        #expect(roll.started == Self.start)
    }

    @Test func onlyALongerPauseStartsANewRollAndTheNewestIsFirst() {
        let pause = PhotoRoll.longestPause
        let photos = [photo(at: 0), photo(at: pause), photo(at: 2 * pause + 1)]
        #expect(PhotoRoll.rolls(of: photos).map { $0.frames.map(\.photo) } == [[photos[2]], [photos[0], photos[1]]])
    }

    @Test func filmsShotInTurnsStayOnTheirOwnRolls() throws {
        let tungsten = try look("Tungsten 800").adjustments
        let digicam = try look("Digicam 2004").adjustments
        let photos = [photo(at: 0), photo(at: 1, tungsten), photo(at: 2), photo(at: 3, digicam), photo(at: 4, tungsten)]
        #expect(
            PhotoRoll.rolls(of: photos).map { $0.frames.map(\.photo) } == [[photos[3]], [photos[1], photos[4]], [photos[0], photos[2]]])
    }

    @Test func tuningAFrameKeepsItOnItsRoll() {
        var photos = [photo(at: 0), photo(at: 1), photo(at: 2)]
        let before = PhotoRoll.rolls(of: photos).map { $0.frames.map(\.id) }
        photos[1].adjustments.warmth = 0.4
        photos[1].adjustments.exposure = 1
        #expect(PhotoRoll.rolls(of: photos).map { $0.frames.map(\.id) } == before)
    }

    @Test func namesEachLookOnceAndIgnoresExposure() throws {
        let everyday = try look("Everyday")
        let warm = try look("Warm Light")
        var brighter = warm.adjustments
        brighter.exposure = 0.7
        var custom = Adjustments()
        custom.tint = 0.5
        let photos = [photo(at: 0, brighter), photo(at: 1), photo(at: 2, warm.adjustments), photo(at: 3, custom)]
        let roll = try #require(PhotoRoll.rolls(of: photos).first)
        #expect(roll.looks(among: CuratedLooks.recipes) == [warm, everyday])
    }

    @Test func aLookThatDiffersOnlyInExposureIsNamedWhenItMatchesExactly() throws {
        var bright = Adjustments()
        bright.exposure = 1
        let saved = try Recipe(name: "Bright Day", adjustments: bright)
        let roll = try #require(PhotoRoll.rolls(of: [photo(at: 0, bright)]).first)
        #expect(roll.looks(among: CuratedLooks.recipes + [saved]) == [saved])
    }
}

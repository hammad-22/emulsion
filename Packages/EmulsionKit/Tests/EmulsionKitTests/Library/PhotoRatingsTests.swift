import EmulsionKit
import Foundation
import Testing

@Test func ratingsSurviveOtherEditsAndClearingOnePhoto() {
    let first = UUID()
    let second = UUID()
    let initial = PhotoRatings.setting(3, for: [first], in: Data())
    let both = PhotoRatings.setting(5, for: [second], in: initial)
    #expect(PhotoRatings.decode(both) == [first: 3, second: 5])
    #expect(PhotoRatings.decode(PhotoRatings.setting(0, for: [first], in: both)) == [second: 5])
    #expect(PhotoRatings.setting(7, for: [first], in: both) == both)
    let invalid = Data([0])
    #expect(PhotoRatings.setting(1, for: [first], in: invalid) == invalid)
}

@Test func severalPhotosAreRatedAtOnce() {
    let (first, second, other) = (UUID(), UUID(), UUID())
    let initial = PhotoRatings.setting(2, for: [first, other], in: Data())
    let rated = PhotoRatings.setting(4, for: [first, second], in: initial)
    #expect(PhotoRatings.decode(rated) == [first: 4, second: 4, other: 2])
    #expect(PhotoRatings.decode(PhotoRatings.setting(0, for: [first, second], in: rated)) == [other: 2])
}

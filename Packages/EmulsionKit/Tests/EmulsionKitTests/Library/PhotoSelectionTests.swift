import EmulsionKit
import Foundation
import Testing

struct PhotoSelectionTests {
    private let photos = (0..<5).map { _ in UUID() }

    @Test func clicksFollowFinder() {
        var selection = PhotoSelection()
        selection.click(photos[1], in: photos)
        selection.click(photos[3], .extend, in: photos)
        #expect(selection.ids == Set(photos[1...3]))
        selection.click(photos[0], .extend, in: photos)
        #expect(selection.ids == Set(photos[0...1]))
        selection.click(photos[4], .toggle, in: photos)
        #expect(selection.ids == [photos[0], photos[1], photos[4]])
        selection.click(photos[4], .toggle, in: photos)
        #expect(selection.ids == Set(photos[0...1]))
        #expect(selection.anchor == photos[0])
        selection.click(photos[2], in: photos)
        #expect(selection.ids == [photos[2]])
    }

    @Test func extendingFromNothingSelectsOnePhoto() {
        var selection = PhotoSelection()
        selection.click(photos[2], .extend, in: photos)
        #expect(selection.ids == [photos[2]])
    }

    @Test func movingStopsAtTheEnds() {
        var selection = PhotoSelection()
        selection.move(by: 1, in: photos)
        #expect(selection.ids == [photos[0]])
        selection.move(by: -1, in: photos)
        #expect(selection.ids == [photos[0]])
        selection.move(by: 9, in: photos)
        #expect(selection.ids == [photos[4]])
        selection.move(by: 1, in: [])
        #expect(selection.ids == [photos[4]])
    }

    @Test func hiddenPhotosLeaveTheSelection() {
        var selection = PhotoSelection()
        selection.selectAll(photos)
        selection.keep([photos[3], photos[2]])
        #expect(selection.ids == [photos[2], photos[3]])
        #expect(selection.anchor == photos[3])
        selection.keep([])
        #expect(selection == PhotoSelection())
    }
}

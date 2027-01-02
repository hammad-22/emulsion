import CoreGraphics
import EmulsionCore
import EmulsionKit
import Testing

@testable import EmulsionUI

struct CropDragTests {
    private static let stage = CGSize(width: 400, height: 500)
    private static let enlarged: CropDraft = {
        var draft = CropDraft(Framing(), photo: CGSize(width: 4000, height: 3000))
        draft.choose(.free)
        draft.movePhoto(by: .zero, magnification: 4)
        return draft
    }()

    private static func isClose(_ one: CropDraft, _ other: CropDraft) -> Bool {
        let (a, b) = (one.shown, other.shown)
        return abs(a.center.x - b.center.x) + abs(a.center.y - b.center.y) < 0.01
            && abs(a.size.width - b.size.width) + abs(a.size.height - b.size.height) < 0.01
    }

    /// A drag that takes over from another finger, or goes on after one, doesn't replay its travel.
    @Test(arguments: [CropDrag.Target.photo, .corner(.topLeft)])
    func aDragStartsFromTheCropAsItIs(target: CropDrag.Target) {
        var drag = CropDrag(target, of: Self.enlarged, translation: CGSize(width: 80, height: 60))
        let same = drag.move(Self.enlarged, translation: CGSize(width: 80, height: 60), in: Self.stage)
        #expect(Self.isClose(same, Self.enlarged))
    }

    @Test func aControlUsedMeanwhileIsKept() {
        var drag = CropDrag(.photo, of: Self.enlarged, translation: .zero)
        var draft = drag.move(Self.enlarged, translation: CGSize(width: 20, height: 0), in: Self.stage)
        draft.flip()
        #expect(drag.move(draft, translation: CGSize(width: 21, height: 0), in: Self.stage).isFlipped)
    }

    @Test func liftingOneFingerOfAPinchKeepsTheEnlargement() {
        var drag = CropDrag(.photo, of: Self.enlarged, translation: .zero)
        var draft = drag.move(Self.enlarged, translation: .zero, magnification: 1, in: Self.stage)
        draft = drag.move(draft, translation: .zero, magnification: 1.5, in: Self.stage)
        let pinched = draft
        #expect(abs(pinched.shown.size.width * 1.5 - Self.enlarged.shown.size.width) < 0.01)
        draft = drag.move(draft, translation: .zero, in: Self.stage)
        #expect(Self.isClose(draft, pinched))
        draft = drag.move(draft, translation: .zero, magnification: 1, in: Self.stage)
        #expect(Self.isClose(draft, pinched), "a second pinch goes on from the first")
    }

    /// The photo moves as far as the fingers, however much they enlarged it.
    @Test(arguments: [1.0, 2.5])
    func thePhotoStaysUnderAPinch(magnification: Double) {
        var drag = CropDrag(.photo, of: Self.enlarged, translation: .zero, magnification: 1)
        let moved = drag.move(Self.enlarged, translation: CGSize(width: 30, height: 0), magnification: magnification, in: Self.stage)
        let points = (Self.enlarged.shown.center.x - moved.shown.center.x) * CropViewport(showing: moved, in: Self.stage).scale
        #expect(abs(points - 30) < 0.01)
    }
}

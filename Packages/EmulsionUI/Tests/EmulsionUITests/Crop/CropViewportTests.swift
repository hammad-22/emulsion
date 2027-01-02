import CoreGraphics
import EmulsionCore
import EmulsionKit
import Testing

@testable import EmulsionUI

struct CropViewportTests {
    private static let stage = CGSize(width: 400, height: 500)

    private static func draft(straighten: Double) -> CropDraft {
        var draft = CropDraft(Framing(), photo: CGSize(width: 4000, height: 3000))
        draft.choose(.square)
        draft.straightenDegrees = straighten
        draft.movePhoto(by: CGSize(width: 250, height: -100), magnification: 1.5)
        return draft
    }

    @Test(arguments: [0.0, 11, -40])
    func aRestingCropFillsTheStageInTheMiddle(straighten: Double) {
        let draft = Self.draft(straighten: straighten)
        let frame = CropViewport(showing: draft, in: Self.stage).frame(of: draft)
        #expect(abs(frame.midX - 200) < 0.001 && abs(frame.midY - 250) < 0.001)
        #expect(abs(frame.width - (400 - 2 * CropViewport.margin)) < 0.001)
    }

    /// The corner follows the finger, and the others stay, while the viewport holds still.
    @Test(arguments: [0.0, 11, -40], CropDraft.Corner.allCases)
    func aDraggedCornerStaysUnderTheFinger(straighten: Double, corner: CropDraft.Corner) {
        var draft = Self.draft(straighten: straighten)
        draft.choose(.free)
        let viewport = CropViewport(showing: draft, in: Self.stage)
        let before = viewport.frame(of: draft)
        let travel = CGSize(width: -30 * corner.direction.x, height: -50 * corner.direction.y)
        draft.drag(corner, by: viewport.distance(travel))
        let after = viewport.frame(of: draft)
        #expect(abs(after.width - (before.width - 30)) < 0.001 && abs(after.height - (before.height - 50)) < 0.001)
        #expect(abs((corner.direction.x < 0 ? after.maxX - before.maxX : after.minX - before.minX)) < 0.001)
        #expect(abs((corner.direction.y < 0 ? after.maxY - before.maxY : after.minY - before.minY)) < 0.001)
    }

    /// The photo's transforms put the crop's center in the middle of the stage.
    @Test func thePhotoIsPlacedUnderItsCrop() {
        let draft = Self.draft(straighten: 11)
        let viewport = CropViewport(showing: draft, in: Self.stage)
        let offset = viewport.photoOffset(of: draft)
        let center = draft.shown.center
        #expect(abs(offset.width + (center.x - 2000) * viewport.scale) < 0.001)
        #expect(abs(offset.height + (center.y - 1500) * viewport.scale) < 0.001)
    }

    @Test func aStageWithoutRoomStillHasAScale() {
        #expect(CropViewport.scale(fitting: CGSize(width: 10, height: 10), in: .zero) > 0)
    }
}

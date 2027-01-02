import CoreGraphics
import EmulsionCore
import Testing

@testable import EmulsionKit

struct CropDraftTests {
    private static let photo = CGSize(width: 4000, height: 3000)

    private static func draft(straighten: Double = 0, shape: CropShape = .original, photo: CGSize = photo) -> CropDraft {
        var draft = CropDraft(Framing(), photo: photo)
        draft.straightenDegrees = straighten
        draft.choose(shape)
        return draft
    }

    private static func isClose(_ a: CGSize, _ b: CGSize, within tolerance: Double = 0.01) -> Bool {
        abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
    }

    /// The crop's corners on the photo.
    private static func corners(_ draft: CropDraft) -> [CGPoint] {
        let (center, size) = draft.shown
        return CropDraft.Corner.allCases.map {
            let offset = draft.onPhoto(CGSize(width: $0.direction.x * size.width / 2, height: $0.direction.y * size.height / 2))
            return CGPoint(x: center.x + offset.width, y: center.y + offset.height)
        }
    }

    @Test func anUntouchedPhotoStaysWithoutAFraming() {
        let draft = CropDraft(Framing(), photo: Self.photo)
        #expect(draft.result == Framing() && draft.shape == .original && !draft.canReset)
        #expect(draft.shown.size == Self.photo)
    }

    /// Opening the screen and tapping Done is no edit.
    @Test func aStoredFramingComesBackAsItWas() {
        var framing = Framing()
        framing.flip()
        framing.turnClockwise()
        framing.straightenDegrees = 7.3
        framing.crop = .init(centerX: 0.4, centerY: 0.6, width: 0.9, height: 0.8)
        #expect(CropDraft(framing, photo: Self.photo).result == framing)
        framing.crop = nil
        #expect(CropDraft(framing, photo: Self.photo).result == framing)
    }

    @Test(arguments: CropShape.allCases, [false, true])
    func aShapeIsTheLargestOnThePhoto(shape: CropShape, isPortrait: Bool) {
        let photo = isPortrait ? CGSize(width: 3000, height: 4000) : Self.photo
        let draft = Self.draft(shape: shape, photo: photo)
        let size = draft.shown.size
        #expect(draft.shape == shape)
        #expect(abs(size.width - photo.width) < 0.01 || abs(size.height - photo.height) < 0.01)
        #expect(shape == .square || (size.height > size.width) == isPortrait)
        let reopened = CropDraft(draft.result, photo: photo).shape
        // A 4:3 photo's own shape is 3:4, and Free is the whole photo until it is dragged.
        #expect(reopened == ([.threeByFour, .free].contains(shape) ? .original : shape))
    }

    @Test func aShapeCanStandOnALandscapePhoto() {
        var draft = Self.draft(shape: .nineBySixteen)
        #expect(draft.canTurnShape)
        draft.turnShape()
        #expect(draft.shape == .nineBySixteen && Self.isClose(draft.shown.size, CGSize(width: 1687.5, height: 3000)))
        draft.choose(.fourByFive)
        #expect(Self.isClose(draft.shown.size, CGSize(width: 2400, height: 3000)), "the next shape stands too")
        #expect(!Self.draft(shape: .square).canTurnShape)
    }

    @Test(arguments: CropDraft.Corner.allCases)
    func aCornerMovesAndTheOppositeOneStays(corner: CropDraft.Corner) {
        var draft = Self.draft(shape: .free)
        draft.movePhoto(by: .zero, magnification: 2)
        let opposite = CropDraft.Corner.allCases.firstIndex { $0.direction == (-corner.direction.x, -corner.direction.y) }!
        let before = Self.corners(draft)[opposite]
        draft.drag(corner, by: CGSize(width: -200 * corner.direction.x, height: 100 * corner.direction.y))
        let after = Self.corners(draft)[opposite]
        #expect(hypot(before.x - after.x, before.y - after.y) < 0.01)
        #expect(Self.isClose(draft.shown.size, CGSize(width: 1800, height: 1600)))
    }

    /// From the whole photo, a corner pulled in on one side and out on the other still moves the side that can.
    @Test func anEdgeOfThePhotoDoesntHoldTheOtherSide() {
        var draft = Self.draft(shape: .free)
        draft.drag(.topRight, by: CGSize(width: -500, height: -300))
        #expect(Self.isClose(draft.shown.size, CGSize(width: 3500, height: 3000)))
    }

    @Test(arguments: [CropShape.original, .square, .nineBySixteen])
    func aHeldShapeKeepsItsShape(shape: CropShape) {
        var draft = Self.draft(straighten: 9, shape: shape)
        let aspect = draft.shown.size.width / draft.shown.size.height
        for distance in [CGSize(width: -700, height: 50), CGSize(width: 900, height: 900), CGSize(width: -9000, height: -9000)] {
            draft.drag(.bottomRight, by: distance)
            #expect(abs(draft.shown.size.width / draft.shown.size.height / aspect - 1) < 1e-6)
            #expect(draft.shape == shape)
        }
    }

    /// Whatever the order of gestures, the crop is on the photo, no smaller than a tenth of its short side, and shown as asked.
    @Test(arguments: [0.0, 3, -20, 45], [CropShape.free, .square, .twoByThree])
    func noGestureLeavesThePhoto(straighten: Double, shape: CropShape) {
        var draft = Self.draft(straighten: straighten, shape: shape)
        var random = SeededGenerator(state: 7)
        for step in 0..<400 {
            let distance = CGSize(width: .random(in: -1500...1500, using: &random), height: .random(in: -1500...1500, using: &random))
            switch step % 5 {
            case 0: draft.movePhoto(by: distance)
            case 1: draft.movePhoto(by: distance, magnification: .random(in: 0.3...3, using: &random))
            case 2: if step % 15 == 2 { draft.turnClockwise() } else { draft.flip() }
            default: draft.drag(CropDraft.Corner.allCases.randomElement(using: &random)!, by: distance)
            }
            let (size, bounds) = (draft.shown.size, CGRect(origin: .zero, size: draft.turnedPhoto).insetBy(dx: -0.01, dy: -0.01))
            #expect(Self.corners(draft).allSatisfy(bounds.contains), "step \(step)")
            #expect(min(size.width, size.height) > 299.9, "step \(step)")
            let stored = CropDraft(draft.result, photo: Self.photo).shown
            #expect(Self.isClose(stored.size, size), "step \(step)")
        }
    }

    @Test func thePhotoFollowsTheFinger() {
        var draft = Self.draft(shape: .square)
        draft.movePhoto(by: CGSize(width: 300, height: 200))
        #expect(draft.shown.center == CGPoint(x: 1700, y: 1500), "no room up or down")
        draft.movePhoto(by: CGSize(width: 9000, height: 0))
        #expect(draft.shown.center == CGPoint(x: 1500, y: 1500))
    }

    @Test func pinchingOutEndsAtTheWholePhoto() {
        var draft = Self.draft()
        draft.movePhoto(by: .zero, magnification: 4)
        #expect(draft.shown.size == CGSize(width: 1000, height: 750) && draft.canReset)
        draft.movePhoto(by: .zero, magnification: 0.1)
        #expect(draft.shown.size == Self.photo && draft.result == Framing())
    }

    /// Straightening shrinks the crop only while it must.
    @Test func levelingAgainGivesTheWholePhotoBack() {
        var draft = Self.draft(straighten: 12)
        #expect(draft.shown.size.width < 3600 && draft.result.crop == nil)
        draft.movePhoto(by: CGSize(width: 40, height: 0))
        draft.straightenDegrees = 0
        #expect(draft.result == Framing())
        draft.straightenDegrees = 90
        #expect(draft.straightenDegrees == 45)
    }

    @Test func turningAndFlippingKeepTheCropAndShape() {
        var draft = Self.draft(straighten: 5, shape: .twoByThree)
        draft.movePhoto(by: CGSize(width: 100, height: 0), magnification: 2)
        let size = draft.shown.size
        draft.turnClockwise()
        #expect(Self.isClose(draft.shown.size, CGSize(width: size.height, height: size.width)) && draft.shape == .twoByThree)
        draft.flip()
        #expect(draft.straightenDegrees == -5 && draft.isFlipped && draft.quarterTurns == 3)
        draft.reset()
        #expect(draft == CropDraft(Framing(), photo: Self.photo))
    }

    /// The digicam shows its own 4:3 frame until the photo has a crop.
    @Test func theDigicamStartsFromItsOwnFrame() {
        let wide = CGSize(width: 6000, height: 4000)
        var draft = CropDraft(Framing(), photo: wide, process: .digicam)
        #expect(Self.isClose(draft.shown.size, CGSize(width: 5333, height: 4000)) && draft.shape == .threeByFour)
        #expect(draft.result == Framing())
        draft.turnClockwise()
        #expect(draft.result.crop == nil && Self.isClose(draft.shown.size, CGSize(width: 4000, height: 5333)))
        draft.straightenDegrees = 2
        #expect(draft.result.crop != nil, "straightened, it isn't the digicam's own frame any more")
        draft.choose(.original)
        draft.straightenDegrees = 0
        #expect(draft.shown.size == CGSize(width: 4000, height: 6000) && draft.result.crop != nil)
    }

    // MARK: Done without a change

    /// An explicit whole-photo crop matters on the digicam, whose own frame is 4:3.
    @Test(arguments: RenderProcess.allCases)
    func doneWithoutAChangeKeepsTheStoredFraming(process: RenderProcess) {
        var wholeCrop = Framing()
        wholeCrop.crop = Framing.Crop()
        var straightened = Framing()
        straightened.straightenDegrees = 5
        var offCenter = Framing()
        offCenter.crop = Framing.Crop(centerX: 0.3, centerY: 0.35, width: 0.4, height: 0.4)
        for stored in [Framing(), wholeCrop, straightened, offCenter] {
            var draft = CropDraft(stored, photo: CGSize(width: 6000, height: 4000), process: process)
            #expect(draft.result == stored)
            draft.flip()
            draft.flip()
            for _ in 0..<4 { draft.turnClockwise() }
            #expect(draft.result == stored, "turned all the way round")
        }
    }

    @Test func aWholePhotoCropSurvivesAnotherChange() {
        var stored = Framing()
        stored.crop = Framing.Crop()
        var draft = CropDraft(stored, photo: CGSize(width: 6000, height: 4000))
        draft.flip()
        #expect(draft.result.crop != nil)
        draft.reset()
        #expect(draft.result == Framing())
    }

    // MARK: Limits

    @Test func aGestureThatCannotEnlargeTheCropKeepsTheSizeAskedFor() {
        for gesture in [0, 1] {
            var draft = CropDraft(Framing(), photo: CGSize(width: 6000, height: 4000))
            draft.straightenDegrees = 12
            if gesture == 0 {
                draft.movePhoto(by: .zero, magnification: 0.9)
            } else {
                draft.drag(.bottomRight, by: CGSize(width: 50, height: 50))
            }
            draft.straightenDegrees = 0
            #expect(draft.result == Framing())
        }
    }

    /// Pinching out past the largest crop of a shape stays there, and leveling gives back what straightening took.
    @Test(arguments: CropShape.allCases.filter { $0 != .free }, [0.9, 0.5, 0.1])
    func pinchingOutKeepsAHeldShape(shape: CropShape, magnification: Double) {
        for straighten in [0.0, 12, -45] {
            var draft = Self.draft(shape: shape)
            let largest = draft.shown.size
            draft.straightenDegrees = straighten
            let shown = draft.shown.size
            draft.movePhoto(by: .zero, magnification: magnification)
            #expect(Self.isClose(draft.shown.size, shown), "at \(straighten)°")
            draft.movePhoto(by: .zero, magnification: 2)
            draft.movePhoto(by: .zero, magnification: magnification)
            let size = draft.shown.size
            #expect(abs(size.width / size.height - largest.width / largest.height) < 1e-6, "at \(straighten)°")
            #expect(size.width <= shown.width + 0.01 || straighten != 0)
        }
        var draft = Self.draft(straighten: 12, shape: shape)
        draft.movePhoto(by: .zero, magnification: magnification)
        draft.straightenDegrees = 0
        #expect(Self.isClose(draft.shown.size, Self.draft(shape: shape).shown.size))
    }

    /// A 3:4 crop on a 16:9 photo is the digicam's own frame, but it was chosen, so film keeps it too.
    @Test func aStoredCropLikeTheDigicamsFrameIsKept() {
        let photo = CGSize(width: 4000, height: 2250)
        var draft = CropDraft(Framing(), photo: photo)
        draft.choose(.threeByFour)
        var digicam = CropDraft(draft.result, photo: photo, process: .digicam)
        digicam.flip()
        #expect(digicam.result.crop != nil)
    }

    @Test func aPanoramasSmallestCropKeepsItsShape() {
        var draft = CropDraft(Framing(), photo: CGSize(width: 12000, height: 2000))
        draft.choose(.square)
        draft.movePhoto(by: .zero, magnification: 1000)
        #expect(abs(draft.shown.size.width - draft.shown.size.height) < 0.001)
    }

    @Test func aTurnedOriginalStillHoldsItsShape() {
        var draft = CropDraft(Framing(), photo: CGSize(width: 1600, height: 1000))
        draft.turnShape()
        #expect(draft.shape == .original)
        #expect(abs(draft.shown.size.height / draft.shown.size.width - 1.6) < 0.001)
        #expect(CropDraft(draft.result, photo: CGSize(width: 1600, height: 1000)).shape == .original)
        draft.choose(.original)
        #expect(draft.result == Framing())
    }
}

/// A fixed sequence, so a failure repeats (SplitMix64).
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var bits = state
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        return bits ^ (bits >> 31)
    }
}

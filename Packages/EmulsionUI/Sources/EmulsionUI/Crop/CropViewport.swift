import CoreGraphics
import EmulsionKit

/// Where the crop screen puts the photo: the crop it shows fills the stage inside its margin, in the middle.
struct CropViewport: Equatable {
    /// The point of the turned photo in the middle of the stage, in the photo's pixels.
    let center: CGPoint
    /// Points per pixel of the photo.
    let scale: CGFloat
    let stage: CGSize

    /// Room around the crop for its corners, and to pull one outward.
    static let margin: CGFloat = 28

    init(showing draft: CropDraft, in stage: CGSize) {
        let (center, size) = draft.shown
        self.center = center
        self.stage = stage
        scale = Self.scale(fitting: size, in: stage)
    }

    static func scale(fitting size: CGSize, in stage: CGSize) -> CGFloat {
        max(min((stage.width - 2 * margin) / size.width, (stage.height - 2 * margin) / size.height), .ulpOfOne)
    }

    /// The crop on the stage. Off the middle only while a corner is dragged and the viewport stays where the drag began.
    func frame(of draft: CropDraft) -> CGRect {
        let (center, size) = draft.shown
        let offset = draft.onScreen(CGSize(width: center.x - self.center.x, height: center.y - self.center.y))
        let (width, height) = (size.width * scale, size.height * scale)
        return CGRect(
            x: stage.width / 2 + offset.width * scale - width / 2, y: stage.height / 2 + offset.height * scale - height / 2,
            width: width, height: height)
    }

    /// From the middle of the turned photo to the middle of the stage, before the photo is straightened.
    func photoOffset(of draft: CropDraft) -> CGSize {
        CGSize(
            width: (draft.turnedPhoto.width / 2 - center.x) * scale, height: (draft.turnedPhoto.height / 2 - center.y) * scale)
    }

    /// A finger's travel in the photo's pixels.
    func distance(_ translation: CGSize) -> CGSize {
        CGSize(width: translation.width / scale, height: translation.height / scale)
    }
}

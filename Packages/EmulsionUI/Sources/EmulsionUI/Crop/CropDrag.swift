import CoreGraphics
import EmulsionKit

/// One gesture on the crop stage, from where it began. It starts over from the crop as it is, without a jump, when a
/// finger joins or leaves a pinch or a control changes the crop meanwhile.
struct CropDrag {
    enum Target: Hashable {
        case corner(CropDraft.Corner)
        /// The photo under the crop.
        case photo
    }

    let target: Target
    private(set) var start: CropDraft
    private var latest: CropDraft
    /// What the gesture had already covered at `start`.
    private var startTranslation: CGSize
    private var startMagnification: CGFloat?

    init(_ target: Target, of draft: CropDraft, translation: CGSize, magnification: CGFloat? = nil) {
        self.target = target
        start = draft
        latest = draft
        startTranslation = translation
        startMagnification = magnification
    }

    /// The draft once the fingers have travelled `translation` and, in a pinch, spread `magnification` times.
    mutating func move(
        _ draft: CropDraft, translation: CGSize, magnification: CGFloat? = nil, in stage: CGSize
    ) -> CropDraft {
        if draft != latest || (magnification == nil) != (startMagnification == nil) {
            self = CropDrag(target, of: draft, translation: translation, magnification: magnification)
        }
        let travel = CGSize(width: translation.width - startTranslation.width, height: translation.height - startTranslation.height)
        var next = start
        switch target {
        case .corner(let corner):
            next.drag(corner, by: CropViewport(showing: start, in: stage).distance(travel))
        case .photo:
            if let magnification, let startMagnification {
                next.movePhoto(by: .zero, magnification: magnification / startMagnification)
            }
            // At the enlarged scale, so the photo stays under the fingers.
            next.movePhoto(by: CropViewport(showing: next, in: stage).distance(travel))
        }
        latest = next
        return next
    }
}

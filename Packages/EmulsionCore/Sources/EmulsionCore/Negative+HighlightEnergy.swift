import Foundation

extension Negative {
    /// This negative with `map` as its measured clipped-highlight energy (MOV-158), carried to this develop's white
    /// balance by `whiteBalanceTransform` (nil: the identity, a develop at the map's own white balance or a photo that
    /// isn't RAW); a nil map removes both.
    public func withHighlightEnergy(_ map: HighlightEnergyMap?, whiteBalanceTransform: WhiteBalanceTransform? = nil) -> Negative {
        Negative(
            image: image, contract: contract, exposureAnchorStops: exposureAnchorStops, asShotWhiteBalance: asShotWhiteBalance,
            clipLevel: clipLevel, clippedHighlights: clippedHighlights, highlightEnergy: map,
            whiteBalanceTransform: map == nil ? nil : whiteBalanceTransform, glowCache: glowCache,
            photoLongEdge: photoLongEdge)
    }

    /// This negative without its measured map, so halation falls back to the look's estimate: compares the two on one photo.
    public func withoutHighlightEnergy() -> Negative { withHighlightEnergy(nil) }
}

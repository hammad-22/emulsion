import Foundation

extension Negative {
    /// This negative with `map` as its measured clipped-highlight energy (MOV-158); nil removes it.
    public func withHighlightEnergy(_ map: HighlightEnergyMap?) -> Negative {
        Negative(
            image: image, contract: contract, exposureAnchorStops: exposureAnchorStops, asShotWhiteBalance: asShotWhiteBalance,
            clipLevel: clipLevel, clippedHighlights: clippedHighlights, highlightEnergy: map)
    }

    /// This negative without its measured map, so halation falls back to the look's estimate: compares the two on one photo.
    public func withoutHighlightEnergy() -> Negative { withHighlightEnergy(nil) }
}
